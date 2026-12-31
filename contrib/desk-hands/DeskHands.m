#import <CoreImage/CoreImage.h>
#import <Cocoa/Cocoa.h>
#import <libproc.h>
#import <Vision/Vision.h>
#import <AVFoundation/AVFoundation.h>
#import <ApplicationServices/ApplicationServices.h>
#define P CGPointMake
#define R CGRectMake
#define later(ms, ...)                                                                                  \
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((ms) * NSEC_PER_MSEC)),                     \
                 dispatch_get_main_queue(),                                                             \
                 ^{                                                                                     \
                     __VA_ARGS__})
static double now(void) { return NSProcessInfo.processInfo.systemUptime; }
static double unit(double a) { return fmax(0, fmin(1, a)); }
static double dist(CGPoint a, CGPoint b) { return hypot(a.x - b.x, a.y - b.y); }
static CGPoint mid(CGRect r) { return P(CGRectGetMidX(r), CGRectGetMidY(r)); }
static CGPoint limit(CGPoint p, CGRect r) {
  return P(fmax(r.origin.x, fmin(CGRectGetMaxX(r) - 1, p.x)),
           fmax(r.origin.y, fmin(CGRectGetMaxY(r) - 1, p.y)));
}
static NSArray *names;
static NSString *remotePeer;
static NSString *sshHost(void) {
  NSString *host = [NSUserDefaults.standardUserDefaults stringForKey:@"SSHHost"];
  NSCharacterSet *allowed =
      [NSCharacterSet characterSetWithCharactersInString:
                          @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-"];
  if (!host.length || [host hasPrefix:@"-"] ||
      [host rangeOfCharacterFromSet:allowed.invertedSet].location != NSNotFound)
    return nil;
  return host;
}
static CGRect desk[5], native[5], tiles[5];
static BOOL simulated;
static int clicks, motions;
static const int tag = 0x444853;
static BOOL mapSetup(void) {
  NSString *path =
      [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/lanhop/layout"];
  NSString *s = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
  if (simulated && [NSProcessInfo.processInfo.arguments containsObject:@"--test"]) {
    s = [NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"example"
                                                                         ofType:@"layout"]
                                  encoding:NSUTF8StringEncoding
                                     error:nil];
  }
  NSArray *rows = nil;
  for (NSString *line in [s componentsSeparatedByString:@"\n"])
    if ([line hasPrefix:@"#@monitors "])
      rows = [NSJSONSerialization
          JSONObjectWithData:[[line substringFromIndex:11] dataUsingEncoding:NSUTF8StringEncoding]
                     options:0
                       error:nil];
  if (![rows isKindOfClass:NSArray.class] || rows.count != 5)
    return NO;
  remotePeer = nil;
  names = @[ @"MacBook", @"Mac-1", @"Mac-2", @"DP-1", @"HDMI-1" ];
  CGRect area = CGRectNull;
  int mask = 0;
  for (NSDictionary *m in rows) {
    if (![m isKindOfClass:NSDictionary.class] || ![m[@"ID"] isKindOfClass:NSString.class])
      return NO;
    NSUInteger k = [names indexOfObject:m[@"ID"]];
    if (k >= 5)
      return NO;
    if (k >= 3) {
      NSString *peer = m[@"Machine"];
      if (![peer isKindOfClass:NSString.class] || !peer.length ||
          (remotePeer && ![remotePeer isEqual:peer]))
        return NO;
      if (!remotePeer && k != 3)
        return NO; // Hotkey entry uses the first remote display.
      remotePeer = peer;
    }
    mask |= 1 << k;
    desk[k] = R([m[@"X"] intValue], [m[@"Y"] intValue], [m[@"W"] intValue], [m[@"H"] intValue]);
    native[k] =
        R([m[@"NativeX"] intValue], [m[@"NativeY"] intValue], desk[k].size.width, desk[k].size.height);
    area = CGRectUnion(area, desk[k]);
  }
  if (mask != 31 || !CGRectEqualToRect(native[3], R(1080, 0, 1920, 1080)) ||
      !CGRectEqualToRect(native[4], R(0, 585, 1080, 1920)) ||
      !CGRectEqualToRect(desk[3], R(0, -1080, 1920, 1080)) ||
      !CGRectEqualToRect(desk[4], R(-1080, -495, 1080, 1920)))
    return NO;
  if (!simulated) {
    NSMutableArray *ext = [NSMutableArray array];
    BOOL built = NO;
    for (NSScreen *screen in NSScreen.screens) {
      CGDirectDisplayID d = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
      if (CGDisplayIsBuiltin(d)) {
        native[0] = CGDisplayBounds(d);
        built = YES;
      } else
        [ext addObject:screen];
    }
    if (!built || ext.count != 2)
      return NO;
    [ext sortUsingComparator:^NSComparisonResult(NSScreen *a, NSScreen *b) {
      return a.frame.origin.x < b.frame.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (int k = 1; k <= 2; k++)
      native[k] = CGDisplayBounds(
          [((NSScreen *)ext[k - 1]).deviceDescription[@"NSScreenNumber"] unsignedIntValue]);
  }
  for (int k = 0; k < 5; k++) {
    if (!CGSizeEqualToSize(native[k].size, desk[k].size))
      return NO;
    CGRect r = desk[k];
    double f = fmin(380 / area.size.width, 238 / area.size.height);
    tiles[k] =
        CGRectInset(R(206 + (r.origin.x - CGRectGetMidX(area)) * f,
                      128 + (r.origin.y - CGRectGetMidY(area)) * f, r.size.width * f, r.size.height * f),
                    2, 2);
  }
  return YES;
}
static int nearest(CGPoint p) {
  int k = 0;
  double best = 1e6;
  for (int i = 0; i < 5; i++) {
    double d = dist(p, limit(p, tiles[i]));
    if (d < best) {
      best = d;
      k = i;
    }
  }
  return k;
}
static BOOL connected(void) {
  if (simulated && [NSProcessInfo.processInfo.arguments containsObject:@"--test"])
    return NO;
  static double last;
  static BOOL cached;
  if (now() - last < .6)
    return cached;
  last = now();
  NSString *s = [NSString
      stringWithContentsOfFile:[NSHomeDirectory()
                                   stringByAppendingString:@"/Library/Application Support/lanhop/status"]
                      encoding:NSUTF8StringEncoding
                         error:nil];
  cached = NO;
  if (remotePeer && [s containsString:@"state=sharing"] &&
      [s containsString:[NSString stringWithFormat:@"seat=%@ ", remotePeer]]) {
    pid_t ids[4096];
    int count = proc_listallpids(ids, sizeof(ids));
    char name[256], path[PROC_PIDPATHINFO_MAXSIZE];
    for (int j = 0; j < count && j < 4096; j++)
      if (proc_name(ids[j], name, sizeof(name)) > 0 && !strncmp(name, "LanHop Desk", 11) &&
          proc_pidpath(ids[j], path, sizeof(path)) > 0 &&
          strstr(path, "/LanHop Desk.app/Contents/MacOS/LanHop Desk")) {
        cached = YES;
        break;
      }
  }
  return cached;
}
static CGPoint cursor(void) {
  CGEventRef e = CGEventCreate(NULL);
  CGPoint p = CGEventGetLocation(e);
  CFRelease(e);
  return p;
}
static void emit(CGEventRef e, int mark) {
  if (!e)
    return;
  CGEventSetIntegerValueField(e, kCGEventSourceUserData, mark);
  if (!simulated)
    CGEventPost(kCGHIDEventTap, e);
  CFRelease(e);
}
static void switchHost(BOOL remote) {
  CGKeyCode k = remote ? 19 : 18;
  CGEventFlags ctrl = kCGEventFlagMaskControl | 1, both = ctrl | kCGEventFlagMaskAlternate | 32;
  CGKeyCode keys[] = {59, 58, k, k, 58, 59};
  CGEventFlags flags[] = {ctrl, both, both, both, ctrl, 0};
  for (int j = 0; j < 6; j++) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, keys[j], j < 3);
    if (j < 2 || j > 3)
      CGEventSetType(e, kCGEventFlagsChanged);
    CGEventSetFlags(e, flags[j]);
    emit(e, tag);
  }
}
static void mouse(CGEventType t, CGPoint p, int dx, int dy, int mark) {
  CGEventRef e = CGEventCreateMouseEvent(NULL, t, p, kCGMouseButtonLeft);
  if (t == kCGEventLeftMouseDown)
    clicks++;
  if (t == kCGEventMouseMoved)
    motions++;
  CGEventSetIntegerValueField(e, kCGMouseEventDeltaX, dx);
  CGEventSetIntegerValueField(e, kCGMouseEventDeltaY, dy);
  CGEventSetIntegerValueField(e, kCGMouseEventClickState, t == kCGEventMouseMoved ? 0 : 1);
  CGEventSetFlags(e, 0);
  emit(e, mark);
}
static void delta(int dx, int dy) { mouse(kCGEventMouseMoved, cursor(), dx, dy, tag); }
static void textAt(NSString *s, CGRect r, CGFloat size, NSColor *c) {
  NSDictionary *a = @{
    NSFontAttributeName : [NSFont systemFontOfSize:size weight:NSFontWeightSemibold],
    NSForegroundColorAttributeName : c
  };
  CGSize z = [s sizeWithAttributes:a];
  [s drawAtPoint:P(CGRectGetMidX(r) - z.width / 2, CGRectGetMidY(r) - z.height / 2) withAttributes:a];
}
@interface Board : NSView
@property int selected, hover;
@property CGPoint aim;
@property double progress;
@property BOOL live;
@end
@implementation Board
- (BOOL)isFlipped {
  return YES;
}
- (void)drawRect:(NSRect)dirty {
  [[NSColor colorWithRed:.055 green:.085 blue:.14 alpha:1] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:15 yRadius:15] fill];
  for (int k = 0; k < 5; k++) {
    NSColor *c = k < 3 ? NSColor.systemCyanColor : NSColor.systemMintColor;
    NSBezierPath *b = [NSBezierPath bezierPathWithRoundedRect:tiles[k] xRadius:9 yRadius:9];
    [[c colorWithAlphaComponent:k == _selected ? .85 : .14] setFill];
    [b fill];
    [(k == _hover ? NSColor.whiteColor : c) setStroke];
    b.lineWidth = k == _hover ? 3 : 1;
    [b stroke];
    textAt(names[k], tiles[k], 14, k == _selected ? NSColor.blackColor : NSColor.whiteColor);
    if (k == _hover) {
      [NSColor.whiteColor setFill];
      NSRectFill(R(tiles[k].origin.x + 8, CGRectGetMaxY(tiles[k]) - 9,
                   (tiles[k].size.width - 16) * _progress, 3));
    }
  }
  if (_live) {
    [NSColor.systemOrangeColor setFill];
    [[NSBezierPath bezierPathWithOvalInRect:R(_aim.x - 6, _aim.y - 6, 12, 12)] fill];
  }
}
@end
typedef struct {
  BOOL ok, open;
  CGPoint xy;
  double gap, scroll, ring, little;
  BOOL shaka, peace;
} Hand;
static const double voiceDwell = .40;
// Distances are expressed in wrist-to-middle-knuckle lengths.
// The projection is rotation independent, so either wrist angle works.
static BOOL shakaShape(double spread, double thumbReach, double thumbOut, double pinkyReach,
                       double pinkyOut, double indexCurl, double middleCurl, double ringCurl,
                       double nearestTip) {
  return spread > 1.23 && thumbReach > .82 && thumbOut > .51 && pinkyReach > 1.13 && pinkyOut > .53 &&
         indexCurl < .10 && middleCurl < .10 && ringCurl < .10 && nearestTip > .38;
}
static double holdProgress(double start, double time) {
  return start > 0 ? unit((time - start) / voiceDwell) : 0;
}
static double span(VNRecognizedPoint *a, VNRecognizedPoint *b) {
  return hypot((a.x - b.x) * 16 / 9., a.y - b.y);
}
#define J(key) [o recognizedPointForJointName:VNHumanHandPoseObservationJointName##key error:nil]
static Hand detect(VNHumanHandPoseObservation *o) {
  VNRecognizedPoint *w = J(Wrist), *m = J(MiddleMCP), *i = J(IndexTip), *t = J(ThumbTip),
                    *a = J(MiddleTip), *r = J(RingTip), *index = J(IndexMCP);
  double z = span(w, m);
  if (z < .052 || w.confidence < .32 || m.confidence < .35 || index.confidence < .3)
    return (Hand){0};
  CGPoint p = P(1 - (index.x + m.x) / 2, 1 - (index.y + m.y) / 2);
  BOOL open = i.confidence > .35 && a.confidence > .35 && span(i, w) > 1.38 * z &&
              span(a, w) > 1.4 * z && span(r, w) > 1.25 * z;
  double gap = i.confidence > .35 && t.confidence > .3 ? span(i, t) / z : -1;
  double scroll = a.confidence > .35 && t.confidence > .3 ? span(a, t) / z : -1;
  VNRecognizedPoint *pink = J(LittleTip);
  double ring = r.confidence > .35 && t.confidence > .3 ? span(r, t) / z : -1;
  double little = pink.confidence > .35 && t.confidence > .3 ? span(pink, t) / z : -1;
  VNRecognizedPoint *ip = J(IndexPIP), *mp = J(MiddlePIP), *rp = J(RingPIP), *pm = J(LittleMCP);
  BOOL shaka =
      ip.confidence > .3 && mp.confidence > .3 && rp.confidence > .3 && pm.confidence > .3 &&
      shakaShape(little, span(t, w) / z, span(t, index) / z, span(pink, w) / z, span(pink, pm) / z,
                 (span(i, w) - span(ip, w)) / z, (span(a, w) - span(mp, w)) / z,
                 (span(r, w) - span(rp, w)) / z, fmin(gap, fmin(scroll, ring)));
  BOOL peace = i.confidence > .45 && a.confidence > .45 && pink.confidence > .32 && r.confidence > .32 &&
               span(i, w) > 1.48 * z && span(a, w) > 1.46 * z && span(i, a) > .38 * z &&
               span(r, w) < 1.13 * z && span(pink, w) < 1.12 * z && gap > .5;
  return (Hand){YES, open, p, gap, scroll, ring, little, shaka, peace};
}
// Fingers are numbered 1 through 4, from index to little finger.
// A negative result means tracking is ambiguous. Zero means separated.
static double separation(Hand h, int finger) {
  switch (finger) {
  case 1:
    return h.gap;
  case 2:
    return h.scroll;
  case 3:
    return h.ring;
  case 4:
    return h.little;
  default:
    return -1;
  }
}
static int contact(Hand h) {
  if (!h.ok)
    return -1;
  int best = 0;
  double low = 100, next = 100;
  for (int i = 1; i <= 4; i++) {
    double d = separation(h, i);
    if (d < 0)
      continue;
    if (d < low) {
      next = low;
      low = d;
      best = i;
    } else
      next = fmin(next, d);
  }
  if (!best)
    return -1;
  if (low > .42)
    return 0;
  if (low > .32 || next - low < .10)
    return -1;
  return best;
}
static NSString *fingerName(int index) {
  return @[ @"Thumb", @"Index", @"Middle", @"Ring", @"Pinky" ][index];
}

static NSString *handyPath = @"/Applications/Handy.app/Contents/MacOS/handy";
static pid_t handyPID(void) {
  for (NSRunningApplication *app in
       [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.pais.handy"])
    if ([app.executableURL.path isEqual:handyPath])
      return app.processIdentifier;
  return 0;
}
static BOOL handyConfigured(void) {
  NSString *path = [NSHomeDirectory()
      stringByAppendingString:@"/Library/Application Support/com.pais.handy/settings_store.json"];
  NSData *data = [NSData dataWithContentsOfFile:path];
  NSDictionary *s = data ? [NSJSONSerialization JSONObjectWithData:data options:0
                                                             error:nil][@"settings"] : nil;
  return [s[@"auto_submit"] isEqual:@NO] && [s[@"paste_method"] isEqual:@"ctrl_v"];
}
static BOOL handyCommand(BOOL cancel) {
  if (simulated)
    return YES;
  if (!handyPID() || (!cancel && !handyConfigured()))
    return NO;
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:handyPath];
  task.arguments = @[ cancel ? @"--cancel" : @"--toggle-transcription" ];
  task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
  task.standardError = NSFileHandle.fileHandleWithNullDevice;
  return [task launchAndReturnError:nil];
}
static id attribute(id item, CFStringRef key) {
  if (!item)
    return nil;
  CFTypeRef out = NULL;
  AXUIElementCopyAttributeValue((__bridge AXUIElementRef)item, key, &out);
  return CFBridgingRelease(out);
}
static BOOL usableField(id field) {
  if (!field)
    return NO;
  NSString *role = attribute(field, kAXRoleAttribute);
  if ([attribute(field, kAXSubroleAttribute) isEqual:@"AXSecureTextField"] ||
      [attribute(field, kAXEnabledAttribute) isEqual:@NO])
    return NO;
  NSNumber *editable = attribute(field, CFSTR("AXEditable"));
  if ([editable isEqual:@NO])
    return NO;
  if ([role isEqual:@"AXTextArea"] || [role isEqual:@"AXTextField"] || [role isEqual:@"AXComboBox"] ||
      [role isEqual:@"AXSearchField"])
    return YES;
  return [editable isEqual:@YES] && attribute(field, kAXSelectedTextRangeAttribute) != nil;
}
// Scan accessibility roles and geometry only. Never ask for field contents.
@interface Box : NSObject
@property(strong) id element;
@property CGRect rect;
@property CGPoint hit;
@end
@implementation Box
@end
static CGRect boundsAX(id e) {
  id a = attribute(e, kAXPositionAttribute), b = attribute(e, kAXSizeAttribute);
  CGPoint p;
  CGSize z;
  if (!a || !b || CFGetTypeID((__bridge CFTypeRef)a) != AXValueGetTypeID() ||
      CFGetTypeID((__bridge CFTypeRef)b) != AXValueGetTypeID())
    return CGRectNull;
  if (!AXValueGetValue((__bridge AXValueRef)a, kAXValueCGPointType, &p) ||
      !AXValueGetValue((__bridge AXValueRef)b, kAXValueCGSizeType, &z))
    return CGRectNull;
  return (CGRect){p, z};
}
static BOOL hitField(id system, id target, CGPoint pt) {
  AXUIElementRef raw = NULL;
  if (AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)system, pt.x, pt.y, &raw) !=
      kAXErrorSuccess)
    return NO;
  id node = CFBridgingRelease(raw);
  for (int j = 0; j < 5 && node; j++) {
    if ([node isEqual:target])
      return YES;
    NSString *role = attribute(node, kAXRoleAttribute);
    if ([role isEqual:@"AXButton"] || [role isEqual:@"AXLink"] || [role isEqual:@"AXWindow"])
      break;
    node = attribute(node, kAXParentAttribute);
  }
  return NO;
}
static BOOL visibleBox(Box *box, id system, CGRect screen) {
  if (!usableField(box.element))
    return NO;
  CGRect r = CGRectIntersection(screen, boundsAX(box.element));
  if (CGRectIsNull(r) || r.size.width < 18 || r.size.height < 10)
    return NO;
  for (NSValue *v in @[
         [NSValue valueWithPoint:mid(r)],
         [NSValue valueWithPoint:P(CGRectGetMinX(r) + 12, CGRectGetMidY(r))],
         [NSValue valueWithPoint:P(CGRectGetMaxX(r) - 15, CGRectGetMidY(r))],
         [NSValue valueWithPoint:P(CGRectGetMidX(r), CGRectGetMaxY(r) - 9)]
       ]) {
    if (hitField(system, box.element, v.pointValue)) {
      box.rect = r;
      box.hit = v.pointValue;
      return YES;
    }
  }
  return NO;
}
static NSArray *getBoxes(CGRect screen, pid_t testPID) {
  double deadline = now() + 1.15;
  NSMutableArray *found = [NSMutableArray array], *nodes = [NSMutableArray array];
  NSMutableSet *apps = [NSMutableSet set], *visited = [NSMutableSet set];
  id system = CFBridgingRelease(AXUIElementCreateSystemWide());
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)system, .075);
  NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
      kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
  for (NSDictionary *info in windows) {
    if (now() > deadline)
      break;
    NSNumber *pid = info[(id)kCGWindowOwnerPID];
    if (!pid || [apps containsObject:pid] || (testPID && pid.intValue != testPID))
      continue;
    if ([info[(id)kCGWindowLayer] intValue] != 0 && pid.intValue != getpid())
      continue;
    CGRect frame;
    if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds],
                                                &frame) ||
        !CGRectIntersectsRect(frame, screen))
      continue;

    [apps addObject:pid];
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid.intValue));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, .06);
    for (id w in attribute(app, kAXWindowsAttribute)) {

      if (CGRectIntersectsRect(boundsAX(w), screen) && ![attribute(w, kAXMinimizedAttribute) boolValue])
        [nodes addObject:w];
    }
  }
  NSArray *fields = @[ @"AXTextArea", @"AXTextField", @"AXComboBox", @"AXSearchField" ];
  NSSet *leaf = [NSSet setWithArray:@[
    @"AXButton", @"AXStaticText", @"AXImage", @"AXMenuBar", @"AXCheckBox", @"AXSlider", @"AXScrollBar",
    @"AXRadioButton", @"AXMenu", @"AXLink"
  ]];
  NSArray *attrs = @[
    (__bridge NSString *)kAXRoleAttribute, (__bridge NSString *)kAXChildrenAttribute, @"AXEditable"
  ];
  for (NSUInteger i = 0; i < nodes.count && i < 3000 && now() < deadline && found.count < 50; i++) {
    @autoreleasepool {
      id node = nodes[i];
      if ([visited containsObject:node])
        continue;
      [visited addObject:node];
      CFArrayRef values = NULL;
      AXUIElementRef el = (__bridge AXUIElementRef)node;
      if (AXUIElementCopyMultipleAttributeValues(el, (__bridge CFArrayRef)attrs, 0, &values) !=
          kAXErrorSuccess)
        continue;
      NSArray *a = CFBridgingRelease(values);
      if (a.count != 3)
        continue;
      NSString *role = a[0];
      if ([fields containsObject:role] || [a[2] isEqual:@YES]) {
        Box *box = [Box new];
        box.element = node;
        if (visibleBox(box, system, screen)) {
          [found addObject:box];
          continue;
        }
      }
      if ([leaf containsObject:role] || ![a[1] isKindOfClass:NSArray.class])
        continue;
      for (id child in a[1]) {
        if (nodes.count >= 4000)
          break;
        [nodes addObject:child];
      }
    }
  }
  [found sortUsingComparator:^NSComparisonResult(Box *a, Box *b) {
    if (a.rect.origin.y != b.rect.origin.y)
      return a.rect.origin.y < b.rect.origin.y ? NSOrderedAscending : NSOrderedDescending;
    return [@(a.rect.origin.x) compare:@(b.rect.origin.x)];
  }];
  return found;
}
static NSArray *scanFields(CGRect screen, pid_t testPID) {
  double start = now();
  NSArray *list = getBoxes(screen, testPID);
  if (!list.count && now() - start < .40) {
    [NSThread sleepForTimeInterval:.12];
    list = getBoxes(screen, testPID);
  }
  return list;
}
static int boxAt(NSArray<Box *> *choices, CGPoint p) {
  int pick = -1;
  double closest = INFINITY;
  for (int i = 0; i < choices.count; i++) {
    CGRect r = choices[i].rect;
    double d = dist(limit(p, r), p) + .008 * dist(mid(r), p);
    if (d < closest) {
      pick = i;
      closest = d;
    }
  }
  return pick;
}
@interface Highlights : NSView
@property(copy) NSArray<Box *> *items;
@property int choice;
@property CGRect screenRect;
@end
@implementation Highlights
- (BOOL)isFlipped {
  return YES;
}
- (void)drawRect:(NSRect)dirty {
  for (int pass = 0; pass < 2; pass++)
    for (int j = 0; j < _items.count; j++) {
      BOOL active = j == _choice;
      if (active != pass)
        continue;
      CGRect r = CGRectInset(CGRectOffset(_items[j].rect, -_screenRect.origin.x, -_screenRect.origin.y),
                             -3, -3);
      NSColor *ink = active ? NSColor.systemOrangeColor : NSColor.systemCyanColor;
      NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:6 yRadius:6];
      [[ink colorWithAlphaComponent:active ? .17 : .05] setFill];
      [path fill];
      [[NSColor.blackColor colorWithAlphaComponent:.8] setStroke];
      path.lineWidth = active ? 6 : 4;
      [path stroke];
      [ink setStroke];
      path.lineWidth = active ? 4 : 2;
      [path stroke];
      CGRect badge = R(MAX(1, r.origin.x - 26), MAX(1, CGRectGetMidY(r) - 11), 24, 22);
      [ink setFill];
      [[NSBezierPath bezierPathWithRoundedRect:badge xRadius:6 yRadius:6] fill];
      textAt([NSString stringWithFormat:@"%d", j + 1], badge, 13, NSColor.blackColor);
    }
}
@end

static id focusedElement(void) {
  id system = CFBridgingRelease(AXUIElementCreateSystemWide());
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)system, .12);
  id field = attribute(system, kAXFocusedUIElementAttribute);
  if (!field)
    return nil;
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)field, .12);
  return field;
}
static id fieldAtFocus(void) {
  id field = focusedElement();
  return usableField(field) ? field : nil;
}
static NSInteger characters(id field) {
  NSNumber *n = attribute(field, kAXNumberOfCharactersAttribute);
  if ([n isKindOfClass:NSNumber.class])
    return n.integerValue;
  id value = attribute(field, kAXValueAttribute);
  if ([value isKindOfClass:NSString.class])
    return [value length];
  return -1;
}
typedef struct {
  CGPoint origin;
  double started, last;
  int count;
} Sweep;
static BOOL swipe(Sweep *s, Hand h, double t) {
  if (!h.ok || !h.open || h.gap < .48) {
    *s = (Sweep){0};
    return NO;
  }
  CGPoint p = h.xy;
  if (!s->count || t - s->last > .16 || t - s->started > .8 || p.x < s->origin.x - .025 ||
      fabs(p.y - s->origin.y) > .135) {
    *s = (Sweep){p, t, t, 1};
    return NO;
  }
  s->last = t;
  s->count++;
  if (s->count >= 4 && p.x - s->origin.x > .205 && t - s->started >= .10) {
    *s = (Sweep){0};
    return YES;
  }
  return NO;
}
typedef NS_ENUM(int, VoicePhase) { Idle, Focus, Speaking, Pasting, Review };

// Input is unmirrored. Only the displayed coordinates are reflected.
typedef struct {
  int stable[2];
  double last;
} RoleFilter;
typedef struct {
  int index[2];
} Roles;
static Roles resolve(RoleFilter *f, VNChirality a, VNChirality b, BOOL reverse, double time) {
  Roles result = {{-1, -1}};
  if (time - f->last > .22)
    *f = (RoleFilter){0};
  f->last = time;
  for (int k = 0; k < 2; k++) {
    VNChirality wanted = (k == 0) != reverse ? VNChiralityLeft : VNChiralityRight;
    BOOL first = a == wanted, second = b == wanted;
    // Neither unknown observations nor duplicate labels can acquire a role.
    if (first == second) {
      f->stable[k] = 0;
      continue;
    }
    f->stable[k] = MIN(3, f->stable[k] + 1);
    if (f->stable[k] == 3)
      result.index[k] = first ? 0 : 1;
  }
  return result;
}
static const CGRect aimArea = {{.20, .23}, {.60, .48}};
static CGPoint mapPoint(CGPoint p) {
  return P(25 + 360 * unit((p.x - aimArea.origin.x) / aimArea.size.width),
           16 + 224 * unit((p.y - aimArea.origin.y) / aimArea.size.height));
}
static NSColor *fingerColor(int digit) {
  static NSArray<NSColor *> *palette;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    palette = @[
      [NSColor colorWithSRGBRed:1 green:.32 blue:.30 alpha:1],
      [NSColor colorWithSRGBRed:1 green:.85 blue:.12 alpha:1],
      [NSColor colorWithSRGBRed:.18 green:1 blue:.47 alpha:1],
      [NSColor colorWithSRGBRed:.16 green:.68 blue:1 alpha:1],
      [NSColor colorWithSRGBRed:1 green:.35 blue:.88 alpha:1]
    ];
  });
  return palette[digit];
}
@interface FingerKey : NSView
@end
@implementation FingerKey
- (void)drawRect:(NSRect)dirty {
  CGFloat step = self.bounds.size.width / 5;
  for (int i = 0; i < 5; i++) {
    CGFloat x = step * i + 4, y = NSMidY(self.bounds);
    NSBezierPath *dot = [NSBezierPath bezierPathWithOvalInRect:R(x, y - 5.5, 11, 11)];
    [fingerColor(i) setFill];
    [dot fill];
    [[NSColor.blackColor colorWithAlphaComponent:.35] setStroke];
    [dot stroke];
    textAt(fingerName(i), R(x + 14, 0, 56, self.bounds.size.height), 13, NSColor.labelColor);
  }
}
@end
@interface Preview : NSView
@property Roles roles;
@property(strong) NSImage *image;
@property(copy) NSArray<VNHumanHandPoseObservation *> *observations;
@property(copy) NSString *left, *right, *message;
@property BOOL painted;
@end
@implementation Preview
- (BOOL)isFlipped {
  return YES;
}
- (void)drawRect:(NSRect)rect {
  CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
  [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:15 yRadius:15] addClip];
  [[NSColor colorWithRed:.055 green:.085 blue:.14 alpha:1] setFill];
  NSRectFill(self.bounds);
  if (!_image) {
    textAt(_message ?: @"Waiting for camera", self.bounds, 14, NSColor.whiteColor);
    return;
  }
  [_image drawInRect:self.bounds
            fromRect:NSZeroRect
           operation:NSCompositingOperationCopy
            fraction:1
      respectFlipped:YES
               hints:nil];
  if (!_painted) {
    _painted = YES;
    fprintf(stderr, "Mirrored camera preview rendered (%ld x %ld)\n", (long)_image.size.width,
            (long)_image.size.height);
  }
  NSColor *orange = NSColor.systemOrangeColor, *blue = NSColor.systemCyanColor;

  for (int i = 0; i < 2; i++) {
    NSColor *c = i ? blue : orange;

    CGRect pill = R(i ? w - 207 : 10, 10, 197, 26);
    [[NSColor colorWithWhite:.025 alpha:.83] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:pill xRadius:9 yRadius:9] fill];
    textAt(i ? _right : _left, pill, 12, c);
  }
  NSBezierPath *guide =
      [NSBezierPath bezierPathWithRoundedRect:R(aimArea.origin.x * w, aimArea.origin.y * h,
                                                aimArea.size.width * w, aimArea.size.height * h)
                                      xRadius:9
                                      yRadius:9];
  CGFloat lengths[] = {5, 4};
  [guide setLineDash:lengths count:2 phase:0];
  [[orange colorWithAlphaComponent:.86] setStroke];
  [guide stroke];
  for (int idx = 0; idx < _observations.count; idx++) {
    VNHumanHandPoseObservation *o = _observations[idx];
    Hand hand = detect(o);
    NSColor *color = !hand.ok                 ? NSColor.whiteColor
                     : _roles.index[0] == idx ? orange
                     : _roles.index[1] == idx ? blue
                                              : NSColor.systemYellowColor;
    VNRecognizedPoint *j[] = {
        J(Wrist),    J(ThumbCMC), J(ThumbMP),   J(ThumbIP),   J(ThumbTip),  J(IndexMCP),  J(IndexPIP),
        J(IndexDIP), J(IndexTip), J(MiddleMCP), J(MiddlePIP), J(MiddleDIP), J(MiddleTip), J(RingMCP),
        J(RingPIP),  J(RingDIP),  J(RingTip),   J(LittleMCP), J(LittlePIP), J(LittleDIP), J(LittleTip)};
    int prev[] = {0, 0, 1, 2, 3, 0, 5, 6, 7, 5, 9, 10, 11, 9, 13, 14, 15, 13, 17, 18, 19};
    // Vision lists the wrist followed by four joints per digit.
    CGPoint points[21] = {0};
    NSBezierPath *lines[6], *dots[6];
    for (int f = 0; f < 6; f++) {
      lines[f] = [NSBezierPath bezierPath];
      dots[f] = [NSBezierPath bezierPath];
      lines[f].lineCapStyle = NSLineCapStyleRound;
    }
    for (int a = 0; a < 21; a++) {
      if (j[a].confidence < .3)
        continue;
      CGPoint p = points[a] = P((1 - j[a].x) * w, (1 - j[a].y) * h);
      int finger = a ? (a - 1) / 4 : 5;
      CGFloat radius = a % 4 == 0 ? 4.1 : 2.6;
      [dots[finger]
          appendBezierPathWithOvalInRect:R(p.x - radius, p.y - radius, radius * 2, radius * 2)];
      if (a && j[prev[a]].confidence >= .3) {
        int segment = (a % 4 == 1 && a > 1) ? 5 : finger;
        [lines[segment] moveToPoint:points[prev[a]]];
        [lines[segment] lineToPoint:p];
      }
    }
    if (j[0].confidence >= .3 && j[17].confidence >= .3) {
      [lines[5] moveToPoint:points[0]];
      [lines[5] lineToPoint:points[17]];
    }
    [[NSColor.blackColor colorWithAlphaComponent:.75] setStroke];
    for (int f = 0; f < 6; f++) {
      lines[f].lineWidth = 4.7;
      [lines[f] stroke];
      dots[f].lineWidth = 2.1;
      [dots[f] stroke];
    }
    for (int f = 5; f >= 0; f--) {
      NSColor *ink = f == 5 ? color : fingerColor(f);
      [ink setStroke];
      lines[f].lineWidth = 2.6;
      [lines[f] stroke];
      [ink setFill];
      [dots[f] fill];
    }
    if (hand.ok) {
      int finger = (hand.shaka && _roles.index[1] == idx) ? 4 : contact(hand);
      if (finger > 0) {
        for (int tip = 4; tip <= 4 + finger * 4; tip += finger * 4) {
          CGPoint pt = points[tip];
          NSBezierPath *halo = [NSBezierPath bezierPathWithOvalInRect:R(pt.x - 7, pt.y - 7, 14, 14)];
          halo.lineWidth = 2;
          [NSColor.whiteColor setStroke];
          [halo stroke];
        }
      }
      CGFloat x = hand.xy.x * w, y = hand.xy.y * h;
      NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:R(x - 7, y - 7, 14, 14)];
      ring.lineWidth = 2;
      [color setFill];
      [ring fill];
      [NSColor.whiteColor setStroke];
      [ring stroke];
      NSString *idText = _roles.index[0] == idx ? @"L" : _roles.index[1] == idx ? @"R" : @"?";
      CGRect badge = R(MAX(2, MIN(w - 24, x - 11)), MAX(38, MIN(h - 24, y + 11)), 22, 21);
      [[NSColor colorWithWhite:.03 alpha:.9] setFill];
      [[NSBezierPath bezierPathWithRoundedRect:badge xRadius:6 yRadius:6] fill];
      textAt(idText, badge, 14, color);
    }
  }
}
@end

// Work even without a MainMenu nib. Route only to the active local field
// editor, leaving all other apps and the LanHop path untouched.
@interface DeskWindow : NSWindow
@property(weak) NSTextField *testBox;
@property(copy) void (^didPaste)(void);
@end
@implementation DeskWindow
- (BOOL)performKeyEquivalent:(NSEvent *)event {
  NSText *editor = self.testBox.currentEditor;
  NSEventModifierFlags mods =
      event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                             NSEventModifierFlagControl | NSEventModifierFlagShift);
  if (editor && self.firstResponder == editor && mods == NSEventModifierFlagCommand) {
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if ([key isEqual:@"v"]) {
      NSString *before = [editor.string copy];
      [editor paste:self];
      if (![editor.string isEqual:before] && self.didPaste)
        self.didPaste();
      return YES;
    }
    if ([key isEqual:@"a"]) {
      [editor selectAll:self];
      return YES;
    }
    if ([key isEqual:@"c"]) {
      [editor copy:self];
      return YES;
    }
    if ([key isEqual:@"x"]) {
      [editor cut:self];
      return YES;
    }
    if ([key isEqual:@"z"]) {
      [editor.undoManager undo];
      return YES;
    }
  }
  return [super performKeyEquivalent:event];
}
@end

@interface Driver : NSObject <NSApplicationDelegate, AVCaptureVideoDataOutputSampleBufferDelegate> {
@public
  NSTask *peerTask;
  NSFileHandle *peerIn;
  BOOL peerFocused, remoteConfirm, peerTestOK, peerTestDone;
  int fixturePID;
  double peerStarted;
  NSPanel *picker;
  Highlights *overlay;
  int pickToken, pickPinch, pickScreen;
  double findSince, pickUntil, pickLast;
  BOOL pickReady, scanning, findLatch;
  CGPoint pickBase, pickPoint;
  VoicePhase voice;
  Sweep sweep;
  BOOL resetSwipe, voiceArmed;
  id targetField;
  NSInteger initialCount;
  pid_t targetPID, handyOwner;
  CGPoint pointAtStart;
  double phaseAt, voiceHold, pasteAt, lastFocusCheck;
  int testEnters;
  NSTextField *voiceLine, *trial;
  RoleFilter roles;
  BOOL reverse;
  Preview *preview;
  CIContext *context;
  BOOL practice, allowInput;
  NSButton *mode;
  DeskWindow *win;
  BOOL inTrial, trialChanged, reuseFocus;
  NSButton *remoteFocus;
  Board *map;
  NSTextField *label, *feedback;
  NSButton *button;
  AVCaptureSession *cam;
  VNDetectHumanHandPoseRequest *vision;
  dispatch_queue_t queue;
  CFMachPortRef head, tail;
  BOOL paused, remote, busy, valid, asked, started, seen, locked, armed, drag, scrolling, waiting;
  double since, lastR, lastL, lastFrame, pressed, quiet, lastPrint;
  int epoch, nclose, nopen, probeID;
  CGPoint pos, base, anchor, filter;
}
- (void)pause;
- (void)manual;
- (void)finishPicker:(NSString *)message;
- (BOOL)sameFieldIfSwipe:(Hand)h time:(double)t;
- (void)releaseDrag;
- (void)endVoice:(NSString *)note;
@end
static CGEventRef observe(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ctx) {
  Driver *d = (__bridge Driver *)ctx;
  if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
    [d pause];
    return e;
  }
  int mark = (int)CGEventGetIntegerValueField(e, kCGEventSourceUserData);
  if (mark == tag || mark == 0x6c68 || mark >= tag + 1 && mark < tag + 100000)
    return e;
  if (type == kCGEventKeyDown && d->voice != Idle && d->handyOwner > 0 &&
      CGEventGetIntegerValueField(e, kCGEventSourceUnixProcessID) == d->handyOwner &&
      CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode) == 9 &&
      (CGEventGetFlags(e) & kCGEventFlagMaskCommand)) {
    d->pasteAt = now();
    return e;
  }
  if (type == kCGEventKeyDown && CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode) == 53) {
    if (d->overlay || d->scanning)
      [d finishPicker:@"Field search cancelled"];
    else
      [d pause];
    return e;
  }
  if (type == kCGEventMouseMoved && d->overlay && !d->remote) {
    d->pickPoint = CGEventGetLocation(e);
    d->overlay.choice = boxAt(d->overlay.items, d->pickPoint);
    d->overlay.needsDisplay = YES;
    return e;
  }
  if (type == kCGEventKeyDown || type == kCGEventLeftMouseDown || type == kCGEventRightMouseDown ||
      type == kCGEventMouseMoved && (abs((int)CGEventGetIntegerValueField(e, kCGMouseEventDeltaX)) +
                                         abs((int)CGEventGetIntegerValueField(e, kCGMouseEventDeltaY)) >
                                     0))
    [d manual];
  return e;
}
static CGEventRef checkTail(CGEventTapProxy p, CGEventType t, CGEventRef e, void *ctx) {
  Driver *d = (__bridge Driver *)ctx;
  if (t == kCGEventMouseMoved && CGEventGetIntegerValueField(e, kCGEventSourceUserData) == d->probeID)
    d->seen = YES;
  return e;
}
@implementation Driver
- (void)status:(NSString *)s {
  if (![label.stringValue isEqual:s]) {
    label.stringValue = s;
    fprintf(stderr, "%s\n", s.UTF8String);
  }
}
- (NSTextField *)line:(NSString *)s y:(int)y size:(int)sz {
  NSTextField *l = [NSTextField labelWithString:s];
  l.font = [NSFont systemFontOfSize:sz weight:sz > 15 ? NSFontWeightBold : NSFontWeightMedium];
  l.frame = R(19, y, 414, sz + 9);
  [win.contentView addSubview:l];
  return l;
}
- (void)voiceStatus:(NSString *)s {
  voiceLine.stringValue = s;
  voiceLine.textColor = voice == Speaking ? NSColor.systemRedColor
                        : voice == Review ? NSColor.systemGreenColor
                                          : NSColor.systemTealColor;
}
- (void)endVoice:(NSString *)note {
  if ((voice == Speaking || voice == Pasting) && !pasteAt)
    handyCommand(YES);
  if (voice != Idle)
    fprintf(stderr, "Dictation end (%d): %s\n", voice, note.UTF8String);
  inTrial = trialChanged = NO;
  voice = Idle;
  targetField = nil;
  pasteAt = 0;
  handyOwner = 0;
  sweep = (Sweep){0};
  voiceHold = 0;
  voiceArmed = NO;
  [self releaseDrag];
  locked = YES;
  map.hover = -1;
  map.live = NO;
  map.needsDisplay = YES;
  [self status:@"Dictation finished   ·   Pointer released"];
  quiet = now() + .6;
  [self voiceStatus:note];
}
- (BOOL)trialFocused {
  return win.isKeyWindow && trial.currentEditor && win.firstResponder == trial.currentEditor;
}
- (id)currentElement {
  return focusedElement();
}
- (void)clearPicker {
  remoteConfirm = NO;
  if (peerTask) {
    [peerIn closeFile];
    peerIn = nil;
    NSTask *old = peerTask;
    peerTask = nil;
    later(350, if (old.running)[old terminate];);
  }
  pickToken++;
  scanning = NO;
  [picker orderOut:nil];
  picker = nil;
  overlay = nil;
  findSince = 0;
  pickPinch = 0;
  pickReady = NO;
  pickLast = 0;
}
- (void)finishPicker:(NSString *)message {
  [self clearPicker];
  [self releaseDrag];
  quiet = now() + .55;
  voiceArmed = NO;
  [self status:message];
  [self voiceStatus:@"Smart mode   ·   Hold 🤙 to dictate. Hold ✌️ to find another field."];
}
- (void)sendPicker:(NSString *)command {
  if (!peerTask.running)
    return;
  @try {
    [peerIn writeData:[[command stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]];
  } @catch (NSException *e) {
    [self finishPicker:@"Remote search interrupted"];
  }
}
- (void)peerResponse:(NSDictionary *)reply {
  if (![reply isKindOfClass:NSDictionary.class] || !remote || !connected() ||
      map.selected != pickScreen || reply[@"error"]) {
    [self finishPicker:@"Remote display changed or unavailable"];
    return;
  }
  if (remoteConfirm) {
    if (![reply[@"focused"] isKindOfClass:NSNumber.class]) {
      [self finishPicker:@"Remote selection failed"];
      return;
    }
    BOOL ok = [reply[@"focused"] boolValue];
    CGPoint q = mid(overlay.items[overlay.choice].rect);
    [self finishPicker:ok ? @"Remote field focused   ·   Hold 🤙 for Handy"
                          : @"Check the remote field   ·   Pinch to click"];
    [self move:q];
    peerFocused = ok;
    if (!ok)
      [self voiceStatus:@"Remote app did not confirm focus. Check the pointer and click manually."];
    if (simulated) {
      peerTestOK = ok;
      peerTestDone = YES;
    }
    return;
  }
  NSArray *rows = reply[@"fields"];
  if (![rows isKindOfClass:NSArray.class] || rows.count > 50) {
    [self finishPicker:@"Unexpected remote reply"];
    return;
  }
  NSMutableArray *boxes = [NSMutableArray array];
  for (NSArray *row in rows) {
    if (![row isKindOfClass:NSArray.class] || row.count != 4)
      continue;
    BOOL validRow = YES;
    for (id v in row)
      if (![v isKindOfClass:NSNumber.class])
        validRow = NO;
    if (!validRow)
      continue;
    CGRect rect = R([row[0] intValue], [row[1] intValue], [row[2] intValue], [row[3] intValue]);
    if (rect.size.width < 8 || rect.size.height < 6 || !CGRectContainsRect(native[pickScreen], rect))
      continue;
    Box *b = [Box new];
    b.rect = rect;
    b.hit = mid(rect);
    [boxes addObject:b];
  }
  fprintf(stderr, "Remote scan %s: %lu visible in %.0f ms\n", [names[pickScreen] UTF8String],
          (unsigned long)boxes.count, (now() - peerStarted) * 1000);
  if (!boxes.count) {
    [self finishPicker:@"No accessible fields on this display"];
    return;
  }
  overlay = [[Highlights alloc] initWithFrame:NSZeroRect];
  overlay.screenRect = native[pickScreen];
  overlay.items = boxes;
  pickPoint = pos;
  overlay.choice = boxAt(boxes, pos);
  pickUntil = now() + 15;
  scanning = NO;
  [self sendPicker:[NSString stringWithFormat:@"s%d", overlay.choice]];
  [self status:[NSString stringWithFormat:@"%@   ·   %lu fields   ·   Pinch to focus", names[pickScreen],
                                          (unsigned long)boxes.count]];
  [self voiceStatus:
            @"Move your right hand toward a numbered box on Ubuntu. Pinch to focus the orange one."];
}
- (void)findOnPeer {
  if (!sshHost()) {
    [self status:@"Set SSHHost to use remote field search"];
    return;
  }
  if (!connected() || !remote || map.selected < 3) {
    [self status:@"Select a connected LanHop display first"];
    return;
  }
  [self clearPicker];
  [self releaseDrag];
  locked = YES;
  voiceHold = 0;
  map.hover = -1;
  map.live = NO;
  map.needsDisplay = YES;
  scanning = YES;
  peerFocused = NO;
  pickScreen = map.selected;
  int token = pickToken;
  peerStarted = now();
  [self status:[NSString stringWithFormat:@"Finding fields on %@…", names[pickScreen]]];
  NSTask *task = [NSTask new];
  task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ssh"];
  NSString *cmd = [NSString stringWithFormat:@"python3 ~/.local/lib/desk-hands/remote_fields.py %@",
                                             pickScreen == 3 ? @"DP-1" : @"HDMI-1"];
  if (simulated && fixturePID > 0)
    cmd = [cmd stringByAppendingFormat:@" %d", fixturePID];
  task.arguments = @[
    @"-T", @"-oBatchMode=yes", @"-oStrictHostKeyChecking=yes", @"-oConnectTimeout=4",
    @"-oClearAllForwardings=yes", sshHost(), cmd
  ];
  NSPipe *input = [NSPipe pipe], *output = [NSPipe pipe];
  task.standardInput = input;
  task.standardOutput = output;
  task.standardError = NSFileHandle.fileHandleWithNullDevice;
  peerTask = task;
  peerIn = input.fileHandleForWriting;
  if (![task launchAndReturnError:nil]) {
    [self finishPicker:@"Could not open the Ubuntu connection"];
    return;
  }
  NSFileHandle *reader = output.fileHandleForReading;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    FILE *stream = fdopen(dup(reader.fileDescriptor), "r");
    char buf[8192];
    if (stream) {
      while (fgets(buf, sizeof(buf), stream)) {
        NSData *data = [NSData dataWithBytes:buf length:strlen(buf)];
        id result = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        dispatch_async(dispatch_get_main_queue(), ^{
          if (token == self->pickToken)
            [self peerResponse:result];
        });
      }
      fclose(stream);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      if (token == self->pickToken)
        [self finishPicker:@"Remote field search closed"];
    });
  });
  later(7500, if (token == self->pickToken && self->scanning &&
                  !self->remoteConfirm)[self finishPicker:@"Remote scan timed out"];);
}

- (void)findFields {
  if (remote || map.selected >= 3) {
    [self findOnPeer];
    return;
  }
  [self clearPicker];
  [self releaseDrag];
  voiceHold = 0;
  locked = YES;
  map.hover = -1;
  map.live = NO;
  map.needsDisplay = YES;
  CGPoint p = cursor();
  pickScreen = map.selected;
  if (pickScreen < 0)
    for (int j = 0; j < 3; j++)
      if (CGRectContainsPoint(native[j], p))
        pickScreen = j;
  if (pickScreen < 0)
    return;
  scanning = YES;
  int token = pickToken;
  CGRect screen = native[pickScreen];
  [self status:[NSString stringWithFormat:@"Finding text boxes on %@…", names[pickScreen]]];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    double start = now();
    NSArray *boxes = scanFields(screen, 0);
    fprintf(stderr, "Field scan: %lu visible in %.0f ms\n", (unsigned long)boxes.count,
            1000 * (now() - start));
    dispatch_async(dispatch_get_main_queue(), ^{
      if (token != self->pickToken)
        return;
      self->scanning = NO;
      if (!boxes.count) {
        [self finishPicker:@"No visible fields found   ·   Try clicking manually"];
        return;
      }
      CGRect frame = screen;
      frame.origin.y = CGDisplayBounds(CGMainDisplayID()).size.height - CGRectGetMaxY(screen);
      NSPanel *window = [[NSPanel alloc]
          initWithContentRect:frame
                    styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                      backing:NSBackingStoreBuffered
                        defer:NO];
      window.opaque = NO;
      window.backgroundColor = NSColor.clearColor;
      window.hasShadow = NO;
      window.ignoresMouseEvents = YES;
      window.level = NSStatusWindowLevel;
      window.collectionBehavior =
          NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
      Highlights *v = [[Highlights alloc] initWithFrame:R(0, 0, screen.size.width, screen.size.height)];
      v.screenRect = screen;
      v.items = boxes;
      v.choice = boxAt(boxes, p);
      self->overlay = v;
      self->picker = window;
      window.contentView = v;
      [window orderFrontRegardless];
      self->pickUntil = now() + 15;
      self->pickPoint = limit(p, screen);
      [self status:[NSString stringWithFormat:@"%lu fields   ·   Pinch to focus orange",
                                              (unsigned long)boxes.count]];
      [self voiceStatus:
                @"Move your open right hand to choose. Pinch thumb and index to focus. Esc cancels."];
    });
  });
}
- (void)confirmBox {
  if (!overlay || overlay.choice < 0)
    return;
  if (remote) {
    if (!peerTask.running || map.selected != pickScreen) {
      [self finishPicker:@"Remote scanner unavailable"];
      return;
    }
    scanning = YES;
    remoteConfirm = YES;
    int check = pickToken;
    [self sendPicker:[NSString stringWithFormat:@"f%d", overlay.choice]];
    later(2200, if (check == self->pickToken &&
                    self->remoteConfirm)[self finishPicker:@"Remote focus not confirmed"];);
    return;
  }
  Box *target = overlay.items[overlay.choice];
  CGRect previous = target.rect, screen = overlay.screenRect;
  [self clearPicker];
  scanning = YES;
  int token = pickToken;
  later(
      65, if (token != self->pickToken) return;
      id system = CFBridgingRelease(AXUIElementCreateSystemWide());
      AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)system, .08);
      if (!visibleBox(target, system, screen) || !CGRectEqualToRect(previous, target.rect)) {
        [self finishPicker:@"Field moved or hidden   ·   Scan again"];
        return;
      } CGPoint q = target.hit;
      [self finishPicker:@"Field selected   ·   Checking focus"]; self->map.selected = self->pickScreen;
      self->pos = q; self->map.needsDisplay = YES; mouse(kCGEventMouseMoved, q, 0, 0, tag);
      mouse(kCGEventLeftMouseDown, q, 0, 0, tag); mouse(kCGEventLeftMouseUp, q, 0, 0, tag);
      int verify = self->pickToken;
      later(300, if (verify != self->pickToken || self->voice != Idle || self->paused) return;
            BOOL ok = [self trialFocused] || [target.element isEqual:fieldAtFocus()];
            [self status:ok ? @"Field focused   ·   Hold 🤙 for Handy"
                            : @"Check the caret before dictating"];););
}
- (void)pickFrame:(Hand)h time:(double)t {
  if (t > pickUntil) {
    [self finishPicker:@"Field search timed out"];
    return;
  }
  if (!h.ok || h.gap < 0) {
    pickPinch = 0;
    pickReady = NO;
    pickLast = 0;
    return;
  }
  if (h.gap > .54)
    pickReady = YES;
  if (h.gap < .4) {
    if (pickReady && contact(h) == 1) {
      if (++pickPinch >= 3)
        [self confirmBox];
    } else
      pickPinch = 0;
    return;
  }
  pickPinch = 0;
  if (!pickLast || t - pickLast > .21) {
    pickBase = h.xy;
    pickLast = t;
    return;
  }
  pickLast = t;
  CGPoint d = P(h.xy.x - pickBase.x, h.xy.y - pickBase.y);
  if (hypot(d.x * 1.78, d.y) < .01)
    return;
  pickBase = h.xy;
  pickPoint = limit(P(pickPoint.x + d.x * 5400, pickPoint.y + d.y * 3050),
                    CGRectInset(overlay.screenRect, 6, 6));
  int best = boxAt(overlay.items, pickPoint);
  if (best != overlay.choice) {
    overlay.choice = best;
    overlay.needsDisplay = YES;
    if (remote)
      [self sendPicker:[NSString stringWithFormat:@"s%d", best]];
  }
  if (remote) {
    [self move:pickPoint];
    return;
  }
  mouse(kCGEventMouseMoved, pickPoint, 0, 0, tag);
  if (map.selected == pickScreen)
    pos = pickPoint;
}

- (void)chooseVoiceTarget {
  reuseFocus = NO;
  if (remote) {
    reuseFocus = peerFocused || remoteFocus.state == NSControlStateValueOn;
  } else if ([self trialFocused]) {
    inTrial = YES;
    reuseFocus = YES;
  } else if (!win.isKeyWindow) {
    id field = [self currentElement];
    if ([attribute(field, kAXSubroleAttribute) isEqual:@"AXSecureTextField"]) {
      [self endVoice:@"Password field focused. Select a regular text box instead."];
      return;
    }
    if (usableField(field)) {
      pid_t pid = 0;
      AXUIElementGetPid((__bridge AXUIElementRef)field, &pid);
      if (pid <= 0 || pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) {
        [self endVoice:@"Focus is changing. Try again when the text box is active."];
        return;
      }
      targetPID = pid;
      targetField = field;
      reuseFocus = YES;
    }
  }
  if (reuseFocus) {
    [self status:@"Smart mode   ·   Keeping text focus"];
    [self voiceStatus:remote ? @"Using the active remote field. Check the caret before speaking."
                             : @"Keeping your insertion point. Waiting for Handy…"];
    return;
  }
  pointAtStart = map.selected >= 0 && !remote ? pos : cursor();
  mouse(kCGEventLeftMouseDown, pointAtStart, 0, 0, tag);
  mouse(kCGEventLeftMouseUp, pointAtStart, 0, 0, tag);
  [self status:@"Smart mode   ·   Focusing under pointer"];
  [self voiceStatus:@"Checking text focus…"];
}
- (void)startVoice:(double)t {
  voiceArmed = NO;
  voiceHold = 0;
  if (!handyPID() || !handyConfigured()) {
    [self voiceStatus:@"Open Handy with auto-submit off and standard paste enabled."];
    return;
  }
  [self releaseDrag];
  locked = YES;
  map.hover = -1;
  map.live = NO;
  map.needsDisplay = YES;
  inTrial = trialChanged = NO;
  voice = Focus;
  phaseAt = t;
  pasteAt = 0;
  targetField = nil;
  handyOwner = handyPID();
  [self chooseVoiceTarget];
}
- (BOOL)sameField {
  if (simulated)
    return YES;
  if (remote)
    return connected() && map.selected >= 3;
  if (inTrial)
    return [self trialFocused];
  return targetField && [targetField isEqual:fieldAtFocus()] &&
         NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == targetPID;
}
- (void)voiceFrame:(Hand)r time:(double)t {
  if (voice == Focus) {
    if (t - phaseAt < (reuseFocus ? .06 : .27))
      return;
    if (reuseFocus && ![self sameField]) {
      [self endVoice:@"Focus changed before recording. Try again."];
      return;
    }
    if (!remote && !reuseFocus) {
      NSPoint local = [trial
          convertPoint:[win convertPointFromScreen:P(pointAtStart.x,
                                                     CGDisplayBounds(CGMainDisplayID()).size.height -
                                                         pointAtStart.y)]
              fromView:nil];
      if (win.isKeyWindow && NSPointInRect(local, trial.bounds) && !trial.currentEditor)
        [win makeFirstResponder:trial];
      inTrial = win.isKeyWindow && trial.currentEditor && win.firstResponder == trial.currentEditor &&
                NSPointInRect(local, trial.bounds);
      if (!inTrial && win.isKeyWindow) {
        [self endVoice:@"Aim inside the Desk Hands test box and try again."];
        return;
      }
    }
    if (!remote && !inTrial && !reuseFocus) {
      targetField = fieldAtFocus();
      if (!targetField) {
        if (t - phaseAt < .75)
          return;
        [self endVoice:@"No editable field detected. Point inside a text box and retry."];
        return;
      }
      pid_t pid = 0;
      AXUIElementGetPid((__bridge AXUIElementRef)targetField, &pid);
      targetPID = pid;
      id a = attribute(targetField, kAXPositionAttribute), b = attribute(targetField, kAXSizeAttribute);
      CGPoint p;
      CGSize z;
      if (a && b && AXValueGetValue((__bridge AXValueRef)a, kAXValueCGPointType, &p) &&
          AXValueGetValue((__bridge AXValueRef)b, kAXValueCGSizeType, &z) && z.width > 0 &&
          z.height > 0 && !CGRectContainsPoint(CGRectInset((CGRect){p, z}, -6, -6), pointAtStart)) {
        [self endVoice:@"Click missed the text box. Aim inside it and retry."];
        return;
      }
    }
    if (!remote && !inTrial)
      initialCount = characters(targetField);
    if (![self sameField] || !handyCommand(NO)) {
      [self endVoice:@"Could not start Handy. Check focus and Handy settings."];
      return;
    }
    voice = Speaking;
    phaseAt = t;
    lastFocusCheck = t;
    sweep = (Sweep){0};
    [self status:@"Handy   ·   Speak when the microphone appears"];
    [self voiceStatus:@"1   Speak, then swipe your open right hand to the right to stop and review."];
    return;
  }
  if (t - lastFocusCheck > .35) {
    lastFocusCheck = t;
    if (![self sameField]) {
      [self endVoice:@"Focus changed. Submission cancelled."];
      return;
    }
  }
  if (t - phaseAt > (voice == Speaking ? 180 : voice == Pasting ? 35 : 60)) {
    [self endVoice:voice == Pasting
                       ? (pasteAt ? @"Paste shortcut detected, but no text change. No Enter sent."
                                  : @"No Handy paste detected. Check Handy’s history. No Enter sent.")
                       : @"Dictation session timed out. No Enter sent."];
    return;
  }
  if (voice == Speaking) {
    if (pasteAt) {
      [self endVoice:@"Handy stopped separately. Review the text manually."];
      return;
    }
    if (t - phaseAt < .95 || ![self sameFieldIfSwipe:r time:t])
      return;
    if (!handyCommand(NO)) {
      [self endVoice:@"Unable to stop Handy. Check its microphone indicator."];
      return;
    }
    voice = Pasting;
    phaseAt = t;
    sweep = (Sweep){0};
    [self status:@"Transcribing…"];
    [self voiceStatus:@"Waiting for Handy to paste. Enter is disabled."];
    return;
  }
  if (voice == Pasting) {
    if (!pasteAt || t - pasteAt < (remote ? 1.3 : .28))
      return;
    if (inTrial && !trialChanged && t - pasteAt > .8)
      [self
          voiceStatus:@"Handy sent the shortcut but the test field has not changed. Enter is disabled."];
    if (![self sameField]) {
      [self endVoice:@"Focus changed. No Enter sent."];
      return;
    }
    if (inTrial) {
      if (!trialChanged || !trial.currentEditor.string.length)
        return;
    } else if (!remote) {
      NSInteger n = characters(targetField);
      if (n <= 0 || n == initialCount)
        return;
    }
    voice = Review;
    phaseAt = t;
    sweep = (Sweep){0};
    resetSwipe = NO;
    [self status:@"Review your text   ·   Esc cancels"];
    [self voiceStatus:
              remote ? @"2   Check the remote paste yourself. Lower your hand, then swipe right to "
                       @"press Enter."
                     : @"2   Review the text. Lower your hand, then swipe right again to press Enter."];
    return;
  }
  if (voice == Review) {
    if (!r.ok || !r.open) {
      resetSwipe = YES;
      sweep = (Sweep){0};
      return;
    }
    if (!resetSwipe && r.xy.x < .46)
      resetSwipe = YES;
    if (!resetSwipe || t - phaseAt < .65 || ![self sameFieldIfSwipe:r time:t])
      return;
    if (inTrial) {
      if (!trialChanged || !trial.currentEditor.string.length) {
        [self endVoice:@"Test box empty. No Enter sent."];
        return;
      }
      [self endVoice:@"Test complete."];
      [self trialReturn:trial];
      [self status:@"Test complete   ·   Nothing sent"];
      return;
    }
    if (!simulated && !remote && characters(targetField) <= 0) {
      [self endVoice:@"Empty field. No Enter sent."];
      return;
    }
    [self endVoice:@"Enter sent. Hold 🤙 again to use the focused field."];
    map.selected = -1;
    [self status:@"Done   ·   Pointer released"];
    peerFocused = NO;
    if (simulated) {
      testEnters++;
      return;
    }
    for (int i = 0; i < 2; i++) {
      CGEventRef e = CGEventCreateKeyboardEvent(NULL, 36, i == 0);
      CGEventSetFlags(e, 0);
      emit(e, tag);
    }
  }
}
- (BOOL)sameFieldIfSwipe:(Hand)h time:(double)t {
  if (!swipe(&sweep, h, t))
    return NO;
  if (![self sameField]) {
    [self endVoice:@"Focus changed. No Enter sent."];
    return NO;
  }
  return YES;
}

- (void)setupTrialPaste {
  win.testBox = trial;
  __weak Driver *weakDriver = self;
  win.didPaste = ^{
    Driver *owner = weakDriver;
    if (owner && owner->inTrial && owner->voice == Pasting) {
      owner->trialChanged = YES;
      owner->pasteAt = now();
      fprintf(stderr, "Test box received a paste and its text changed.\n");
    }
  };
}
- (void)trialReturn:(NSTextField *)sender {
  [self voiceStatus:@"Test complete   ·   Return received here. Nothing was sent."];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"];
  fprintf(stderr, "Handy detected=%d, paste settings compatible=%d\n", handyPID() > 0,
          handyConfigured());
  fprintf(stderr, "Desk Hands build %s\n", build.UTF8String);
  fprintf(stderr, "At launch: camera=%d accessibility=%d\n",
          [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] ==
              AVAuthorizationStatusAuthorized,
          AXIsProcessTrusted());
  win = [[DeskWindow alloc] initWithContentRect:R(0, 0, 924, 585)
                                      styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                NSWindowStyleMaskMiniaturizable
                                        backing:NSBackingStoreBuffered
                                          defer:NO];
  win.releasedWhenClosed = NO;
  win.title = [NSString stringWithFormat:@"Desk Hands  ·  Build %@", build];
  win.level = NSFloatingWindowLevel;
  win.collectionBehavior =
      NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
  [self line:@"Desk Hands" y:536 size:23];
  label = [self line:@"" y:504 size:14];
  label.textColor = NSColor.systemTealColor;
  map = [[Board alloc] initWithFrame:R(19, 242, 412, 256)];
  map.selected = map.hover = -1;
  [win.contentView addSubview:map];
  feedback = [self line:@"Blue   Mac displays      •      Mint   LanHop" y:212 size:13];
  [self line:@"Left   Open your palm and dwell on a tile. Lower to lock." y:183 size:13];
  [self line:@"Right   Move • pinch to click • hold and move to drag" y:160 size:13];
  [self line:@"Esc pauses   ·   ⌃⌥1 returns to Mac" y:14 size:12];
  button = [NSButton buttonWithTitle:@"Pause" target:self action:@selector(toggle:)];
  button.frame = R(290, 10, 145, 34);
  [win.contentView addSubview:button];
  preview = [[Preview alloc] initWithFrame:R(450, 242, 455, 256)];
  [win.contentView addSubview:preview];
  context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates : @NO}];
  [self line:@"Camera   /   Mirrored" y:536 size:19].frame = R(450, 536, 290, 28);
  [self line:@"L selects a display   ·   R moves the pointer   ·   ? uncertain" y:504 size:14].frame =
      R(450, 504, 455, 23);
  [win.contentView addSubview:[[FingerKey alloc] initWithFrame:R(450, 209, 455, 29)]];
  [self line:@"🤙  Thumb and pinky out for Handy. Ring finger scrolls." y:183 size:13].frame =
      R(450, 183, 455, 22);
  [self line:@"✌️ Hold to find text boxes. Pinch to focus the orange one." y:160 size:13].frame =
      R(450, 160, 455, 22);
  voiceLine = [self line:@"" y:119 size:15];
  voiceLine.frame = R(19, 119, 885, 25);
  [self voiceStatus:
            @"Smart mode   ·   Hold 🤙 to use the active text box or click the one under your pointer."];
  trial = [NSTextField textFieldWithString:@""];
  trial.frame = R(19, 67, 884, 36);
  trial.font = [NSFont systemFontOfSize:16];
  trial.placeholderString = @"Try dictation here. Enter stays inside this test box and sends nothing.";
  [self setupTrialPaste];
  trial.target = self;
  trial.action = @selector(trialReturn:);
  [win.contentView addSubview:trial];
  mode = [NSButton checkboxWithTitle:@"Practice mode" target:self action:@selector(practiceChanged:)];
  mode.frame = R(450, 14, 175, 28);
  [win.contentView addSubview:mode];
  reverse = [NSUserDefaults.standardUserDefaults boolForKey:@"reverseVision"];
  NSButton *swap = [NSButton checkboxWithTitle:@"Reverse hand labels"
                                        target:self
                                        action:@selector(reverseChanged:)];
  swap.frame = R(660, 14, 230, 28);
  swap.state = reverse ? NSControlStateValueOn : NSControlStateValueOff;
  [win.contentView addSubview:swap];
  remoteFocus = [NSButton checkboxWithTitle:@"Remote field already focused" target:nil action:NULL];
  remoteFocus.frame = R(645, 37, 260, 25);
  remoteFocus.toolTip = @"Skip the LanHop click. Verify that the remote caret is in the intended field.";
  [win.contentView addSubview:remoteFocus];
  win.initialFirstResponder = button;
  [win center];
  [win makeKeyAndOrderFront:nil];
  [NSApp activateIgnoringOtherApps:YES];
  queue = dispatch_queue_create("local.deskhands.capture", DISPATCH_QUEUE_SERIAL);
  vision = [VNDetectHumanHandPoseRequest new];
  vision.maximumHandCount = 2;
  valid = mapSetup();
  map.needsDisplay = YES;
  [NSNotificationCenter.defaultCenter addObserver:self
                                         selector:@selector(changed:)
                                             name:NSApplicationDidChangeScreenParametersNotification
                                           object:nil];
  [NSTimer scheduledTimerWithTimeInterval:.4
                                  repeats:YES
                                    block:^(NSTimer *t) {
                                      [self tick];
                                    }];
  [self tick];
}
- (void)changed:(NSNotification *)n {
  [self pause];
  valid = mapSetup();
  map.needsDisplay = YES;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a {
  return YES;
}
- (void)applicationWillTerminate:(NSNotification *)n {
  [self stopRoute];
}
- (void)releaseDrag {
  if (drag)
    mouse(kCGEventLeftMouseUp, remote ? cursor() : pos, 0, 0, tag);
  drag = waiting = armed = scrolling = NO;
  nclose = nopen = 0;
  lastR = 0;
}
- (void)stopRoute {
  peerFocused = NO;
  [self clearPicker];
  if (voice != Idle)
    [self endVoice:@"Dictation cancelled. No Enter sent."];
  voiceArmed = NO;
  voiceHold = 0;
  epoch++;
  busy = NO;
  [self releaseDrag];
  if (remote)
    switchHost(NO);
  remote = NO;
  map.selected = map.hover = -1;
  map.live = NO;
  map.needsDisplay = YES;
  locked = NO;
}
- (void)manual {
  peerFocused = NO;
  if (paused)
    return;
  if (overlay || scanning)
    [self finishPicker:@"Field search closed"];
  findSince = 0;
  voiceArmed = NO;
  voiceHold = 0;
  if (voice != Idle)
    [self endVoice:@"Manual input   ·   Swipe submission cancelled"];
  quiet = now() + .65;
  if (map.selected >= 0 || busy) {
    [self releaseDrag];
    epoch++;
    busy = NO;
    map.selected = -1;
    map.hover = -1;
    map.live = NO;
    map.needsDisplay = YES;
    locked = YES;
    [self status:@"Manual input   ·   Lower left hand, then select again"];
  }
}
- (void)pause {
  if (paused)
    return;
  [self stopRoute];
  paused = YES;
  preview.image = nil;
  preview.observations = nil;
  preview.message = @"Camera paused";
  preview.needsDisplay = YES;
  feedback.stringValue = @"Tracking paused";
  button.title = @"Resume";
  [self status:@"Paused   ·   Camera off"];
  dispatch_async(queue, ^{
    [self->cam stopRunning];
  });
}
- (void)reverseChanged:(NSButton *)sender {
  [self stopRoute];
  reverse = sender.state == NSControlStateValueOn;
  [NSUserDefaults.standardUserDefaults setBool:reverse forKey:@"reverseVision"];
  roles = (RoleFilter){0};
  quiet = now() + .4;
  if (!paused && allowInput)
    [self status:@"Show your open left palm to choose a display"];
}
- (void)practiceChanged:(NSButton *)sender {
  [self stopRoute];
  practice = sender.state == NSControlStateValueOn;
  quiet = now() + .35;
  if (!practice)
    [self voiceStatus:@"Handy   ·   Hold 🤙 for 0.4 seconds to dictate"];
  if (!paused && allowInput)
    [self status:practice ? @"Practice   ·   Input disabled"
                          : @"Show your open left palm to choose a display"];
}
- (void)toggle:(id)sender {
  if (paused) {
    paused = NO;
    started = NO;
    valid = mapSetup();
    [self tick];
    return;
  }
  if (!AXIsProcessTrusted() || [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] !=
                                   AVAuthorizationStatusAuthorized) {
    NSString *pane = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] ==
                             AVAuthorizationStatusAuthorized
                         ? @"Accessibility"
                         : @"Camera";
    if ([pane isEqual:@"Accessibility"])
      AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)
                                        @{(__bridge NSString *)kAXTrustedCheckOptionPrompt : @YES});
    [NSWorkspace.sharedWorkspace
        openURL:[NSURL URLWithString:[@"x-apple.systempreferences:com.apple.preference.security?Privacy_"
                                         stringByAppendingString:pane]]];
    return;
  }
  [self pause];
}
- (BOOL)setupTaps {
  if (head && tail) {
    CGEventTapEnable(head, true);
    CGEventTapEnable(tail, true);
    return YES;
  }
  CGEventMask mask = CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventKeyDown) |
                     CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventRightMouseDown);
  if (!head)
    head = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, mask,
                            observe, (__bridge void *)self);
  if (!tail)
    tail =
        CGEventTapCreate(kCGAnnotatedSessionEventTap, kCGTailAppendEventTap, kCGEventTapOptionListenOnly,
                         CGEventMaskBit(kCGEventMouseMoved), checkTail, (__bridge void *)self);
  if (!head || !tail)
    return NO;
  for (int k = 0; k < 2; k++) {
    CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, k ? head : tail, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
    CFRelease(src);
  }
  return YES;
}
- (void)tick {
  if (paused)
    return;
  if (!valid) {
    [self status:@"Check the five displays and LanHop layout"];
    return;
  }
  button.title = @"Open Settings";
  AVAuthorizationStatus a = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
  if (a != AVAuthorizationStatusAuthorized) {
    [self status:@"Allow Camera access for Desk Hands"];
    if (a == AVAuthorizationStatusNotDetermined && !asked) {
      asked = YES;
      [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo
                               completionHandler:^(BOOL x){
                               }];
    }
    return;
  }
  BOOL trusted = AXIsProcessTrusted();
  if (!trusted) {
    if (allowInput) {
      [self stopRoute];
      allowInput = NO;
    }
    [self status:@"Preview only   ·   Enable Accessibility for control"];

  } else {
    button.title = @"Pause";
    if (!allowInput) {
      allowInput = [self setupTaps];
      [self status:allowInput ? @"Show your open left palm to choose a display"
                              : @"Preview only   ·   Reopen to enable input"];
    }
  }
  if (started) {
    if (now() - lastFrame > 3) {
      [self pause];
      [self status:@"Camera stalled   ·   Resume to retry"];
      return;
    }
    if (remote && !connected()) {
      [self stopRoute];
      [self status:@"LanHop disconnected   ·   Select again"];
    }
    return;
  }

  if (!cam) {
    AVCaptureDevice *dev =
        [AVCaptureDevice defaultDeviceWithDeviceType:AVCaptureDeviceTypeBuiltInWideAngleCamera
                                           mediaType:AVMediaTypeVideo
                                            position:AVCaptureDevicePositionUnspecified];
    AVCaptureDeviceInput *in = dev ? [AVCaptureDeviceInput deviceInputWithDevice:dev error:nil] : nil;
    AVCaptureVideoDataOutput *out = [AVCaptureVideoDataOutput new];
    out.alwaysDiscardsLateVideoFrames = YES;
    [out setSampleBufferDelegate:self queue:queue];
    cam = [AVCaptureSession new];
    if (!in || ![cam canAddInput:in] || ![cam canAddOutput:out]) {
      [self status:@"Camera unavailable"];
      cam = nil;
      return;
    }
    [cam addInput:in];
    [cam addOutput:out];
    cam.sessionPreset = AVCaptureSessionPreset1280x720;
    AVCaptureConnection *c = [out connectionWithMediaType:AVMediaTypeVideo];
    if (c.isVideoMirroringSupported) {
      c.automaticallyAdjustsVideoMirroring = NO;
      c.videoMirrored = NO;
    }
  }
  started = YES;
  lastFrame = now() + 5;
  if (allowInput)
    [self status:@"Starting camera…"];
  dispatch_async(queue, ^{
    [self->cam startRunning];
  });
}
- (void)probe:(void (^)(BOOL))done {
  seen = NO;
  probeID = tag + 1 + (epoch % 40000) * 2 + (remote ? 1 : 0);
  int token = epoch;
  mouse(kCGEventMouseMoved, cursor(), 0, 0, probeID);
  later(120, if (token == self->epoch) done(self->seen););
}
- (void)failed:(NSString *)reason {
  [self stopRoute];
  locked = YES;
  [self status:reason];
}
- (void)ready:(int)k {
  pos = mid(native[k]);
  map.selected = k;
  busy = NO;
  lastR = 0;
  quiet = now() + .18;
  map.needsDisplay = YES;
  [self status:[NSString stringWithFormat:@"%@   ·   Raise your right hand", names[k]]];
}
- (void)select:(int)k {
  peerFocused = NO;
  if (busy || paused)
    return;
  [self releaseDrag];
  locked = YES;
  busy = YES;
  int token = ++epoch;
  map.selected = -1;
  map.hover = -1;
  map.needsDisplay = YES;
  [self status:[NSString stringWithFormat:@"Switching to %@…", names[k]]];
  BOOL online = connected();
  if (k >= 3 && !online) {
    [self failed:@"LanHop remote unavailable"];
    return;
  }
  if (online || remote)
    switchHost(NO);
  remote = NO;
  later(140, if (token != self->epoch) return; [self probe:^(BOOL local) {
          if (!local) {
            [self failed:@"Mac focus unconfirmed   ·   Press ⌃⌥1 and retry"];
            return;
          }
          if (k < 3) {
            mouse(kCGEventMouseMoved, mid(native[k]), 0, 0, tag);
            [self ready:k];
            return;
          }
          self->remote = YES;
          switchHost(YES);
          later(180, if (token != self->epoch) return; [self probe:^(BOOL onMac) {
                  if (onMac || !connected() || !CGEventTapIsEnabled(self->tail)) {
                    [self failed:@"LanHop did not capture input   ·   Try again"];
                    return;
                  }
                  // The hotkey enters a desktop gap. LanHop normalizes the first
                  // nonzero delta to the first remote display's centre (DP-1).
                  delta(0, 270);
                  later(
                      65, if (token != self->epoch) return; if (k == 3) {
                        delta(0, -270);
                        [self ready:k];
                        return;
                      }
                      // y=810 crosses the shared 495-pixel seam.
                      delta(-1500, 0);
                      later(
                          65, if (token == self->epoch) {
                            delta(0, 735);
                            [self ready:k];
                          }););
                }];);
        }];);
}
- (void)move:(CGPoint)p {
  p = limit(p, CGRectInset(native[map.selected], 3, 3));
  p = P(round(p.x), round(p.y));
  if (dist(p, pos) < 1)
    return;
  mouse(drag ? kCGEventLeftMouseDragged : kCGEventMouseMoved, remote ? cursor() : p,
        remote ? p.x - pos.x : 0, remote ? p.y - pos.y : 0, tag);
  pos = p;
}
- (void)right:(Hand)h time:(double)t {
  if (!h.ok || h.gap < 0) {
    if (t - lastR > .15)
      [self releaseDrag];
    return;
  }
  if (!lastR || t - lastR > .22) {
    [self releaseDrag];
    base = filter = h.xy;
    anchor = pos;
    lastR = t;
    return;
  }
  lastR = t;
  if (!armed) {
    if (h.gap > .55) {
      if (++nopen >= 3) {
        armed = YES;
        base = filter = h.xy;
        anchor = pos;
      }
    } else
      nopen = 0;
    return;
  }
  if (h.gap < .32 && !waiting) {
    peerFocused = NO;
    if (++nclose >= 2) {
      waiting = YES;
      pressed = t;
      base = h.xy;
      anchor = pos;
    }
    return;
  }
  if (waiting) {
    if (h.gap > .48) {
      if (!drag)
        mouse(kCGEventLeftMouseDown, remote ? cursor() : pos, 0, 0, tag);
      mouse(kCGEventLeftMouseUp, remote ? cursor() : pos, 0, 0, tag);
      drag = waiting = NO;
      nclose = 0;
      base = filter = h.xy;
      anchor = pos;
      return;
    }
    if (!drag && t - pressed > .32 && dist(h.xy, base) > .023) {
      drag = YES;
      mouse(kCGEventLeftMouseDown, remote ? cursor() : pos, 0, 0, tag);
      filter = base;
    }
    if (!drag)
      return;
  } else {
    nclose = 0;
    if (h.gap < .43)
      return;
    if (h.ring >= 0 && h.ring < (scrolling ? .48 : .28) && h.scroll > .36) {
      if (!scrolling) {
        scrolling = YES;
        base = h.xy;
      }
      int amount = (h.xy.y - base.y) * 120;
      if (amount) {
        emit(CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, -amount), tag);
        base = h.xy;
      }
      return;
    }
    if (scrolling) {
      scrolling = NO;
      anchor = pos;
      base = filter = h.xy;
      return;
    }
  }
  double a = .19 + .45 * unit(dist(filter, h.xy) / .06);
  filter = P(filter.x + (h.xy.x - filter.x) * a, filter.y + (h.xy.y - filter.y) * a);
  CGPoint d = P(filter.x - base.x, filter.y - base.y);
  if (hypot(d.x * 1.78, d.y) < .005)
    return;
  double gain = unit(hypot(d.x * 1.78, d.y) / .053);
  double g = 2150 + 5300 * gain;
  [self move:P(pos.x + d.x * g, pos.y + d.y * g * .5625)];
  base = filter;
}
- (void)frame:(Hand)l right:(Hand)r time:(double)t {
  if (paused || !started || now() - t > .4)
    return;
  if (lastFrame > t)
    fprintf(stderr, "Camera and Vision running. LanHop connected=%d\n", connected());
  lastFrame = t;
  if (practice || !allowInput) {
    if (practice)
      [self voiceStatus:r.shaka ? @"🤙   Handy pose detected   ·   Practice only"
                                : @"Practice   ·   Extend your right thumb and pinky, folding the three "
                                  @"middle fingers."];
    map.live = l.ok;
    map.hover = -1;
    map.progress = 0;
    if (l.ok) {
      map.aim = mapPoint(l.xy);
      if (l.open)
        map.hover = nearest(map.aim);
    }
    map.needsDisplay = YES;
    feedback.stringValue =
        map.hover >= 0
            ? [NSString stringWithFormat:@"Aiming at %@   ·   Input disabled", names[map.hover]]
            : @"Preview only   ·   Input disabled";
    return;
  }
  if (voice != Idle) {
    [self voiceFrame:r time:t];
    return;
  }
  if (scanning)
    return;
  if (overlay) {
    [self pickFrame:r time:t];
    return;
  }
  if (busy || t < quiet)
    return;
  if (!r.ok || !r.peace) {
    findSince = 0;
    findLatch = NO;
  }
  if (r.ok && r.peace && !drag && !waiting) {
    if (!findLatch) {
      if (!findSince)
        findSince = t;
      if (t - findSince >= .4) {
        findLatch = YES;
        [self findFields];
      }
    }
    return;
  }
  if (r.ok && !r.shaka && r.gap > .5 && r.scroll > .48 && contact(r) == 0)
    voiceArmed = YES;
  if (r.ok && r.shaka && !drag && !waiting) {
    if (!voiceArmed || (remote && map.selected < 3)) {
      [self voiceStatus:remote && map.selected < 3
                            ? @"Select the remote display again before dictating."
                            : @"Open your right hand, then hold 🤙 to start Handy."];
      [self releaseDrag];
      return;
    }
    if (!voiceHold) {
      voiceHold = t;
      [self releaseDrag];
      map.hover = -1;
      map.live = NO;
      map.needsDisplay = YES;
    }
    double progress = holdProgress(voiceHold, t);
    [self voiceStatus:[NSString stringWithFormat:@"🤙   Hold to start Handy   ·   %d%%",
                                                 (int)(100 * progress)]];
    if (progress >= 1)
      [self startVoice:t];
    return;
  }
  if (voiceHold) {
    voiceHold = 0;
    [self voiceStatus:@"Handy   ·   Hold 🤙 for 0.4 seconds to dictate"];
  }
  if (r.ok && r.scroll > 0 && r.scroll < .42 && r.gap > .4 && !drag && !waiting) {
    [self releaseDrag];
    return;
  }
  if (!l.ok || !l.open) {
    if (t - lastL > .22) {
      locked = NO;
      map.live = NO;
      map.hover = -1;
      map.progress = 0;
    }
  } else {
    lastL = t;
    CGPoint p = mapPoint(l.xy);
    if (map.live)
      p = P(map.aim.x * .62 + p.x * .38, map.aim.y * .62 + p.y * .38);
    map.aim = p;
    map.live = YES;
    if (!locked && !drag) {
      int k = nearest(p);
      if (k != map.hover) {
        map.hover = k;
        since = t;
        [self releaseDrag];
      }
      map.progress = unit((t - since) / .68);
      if (map.progress >= 1) {
        [self select:k];
        return;
      }
    }
  }
  map.needsDisplay = YES;
  if (map.hover >= 0) {
    [self status:[NSString stringWithFormat:@"Hold to select %@", names[map.hover]]];
  } else if (map.selected >= 0) {
    [self right:r time:t];
    [self status:[NSString stringWithFormat:@"%@   ·   %@", names[map.selected],
                                            drag        ? @"Dragging"
                                            : scrolling ? @"Scrolling"
                                            : waiting   ? @"Pinched"
                                            : armed     ? @"Pointer active"
                                                        : @"Open your right hand"]];
  } else if ([label.stringValue hasPrefix:@"Starting"] || [label.stringValue hasPrefix:@"Hold"])
    [self status:@"Show your open left palm to choose a display"];
  feedback.stringValue =
      [NSString stringWithFormat:@"Left   %@          Right   %@          LanHop   %@",
                                 locked ? @"locked"
                                 : l.ok ? @"seen"
                                        : @"—",
                                 r.ok ? @"seen" : @"—", connected() ? @"online" : @"offline"];
}
- (void)captureOutput:(AVCaptureOutput *)o
    didOutputSampleBuffer:(CMSampleBufferRef)b
           fromConnection:(AVCaptureConnection *)c {
  @autoreleasepool {
    double t = now();
    VNImageRequestHandler *h =
        [[VNImageRequestHandler alloc] initWithCMSampleBuffer:b
                                                  orientation:kCGImagePropertyOrientationUp
                                                      options:@{}];
    if (![h performRequests:@[ vision ] error:nil])
      return;
    CIImage *frame = [[CIImage imageWithCVPixelBuffer:CMSampleBufferGetImageBuffer(b)]
        imageByApplyingOrientation:kCGImagePropertyOrientationUpMirrored];
    frame = [frame imageByApplyingTransform:CGAffineTransformMakeScale(.75, .75)];
    CGImageRef pixels = [context createCGImage:frame fromRect:frame.extent];
    NSArray *hands = [vision.results copy];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!self->paused && now() - t < .4) {
        Hand samples[2] = {0};
        VNChirality labels[2] = {0};
        for (int i = 0; i < MIN(hands.count, 2); i++) {
          VNHumanHandPoseObservation *obs = hands[i];
          samples[i] = detect(obs);
          labels[i] = obs.chirality;
        }
        Roles ids = resolve(&self->roles, labels[0], labels[1], self->reverse, t);
        Hand l = ids.index[0] < 0 ? (Hand){0} : samples[ids.index[0]];
        Hand r = ids.index[1] < 0 ? (Hand){0} : samples[ids.index[1]];
        if (!l.ok) {
          self->map.hover = -1;
          self->map.progress = 0;
          self->map.live = NO;
        }
        if (t - self->lastFrame > .22) {
          self->voiceHold = 0;
          self->findSince = 0;
          self->pickPinch = 0;
        }
        if (!r.ok && (self->waiting || self->drag || self->armed))
          [self releaseDrag];
        [self frame:l right:r time:t];
        Preview *v = self->preview;
        v.roles = ids;
        if (pixels)
          v.image = [[NSImage alloc] initWithCGImage:pixels size:NSZeroSize];
        v.observations = hands;
        NSString *left = !l.ok                  ? @"Raise palm"
                         : self->busy           ? @"Switching"
                         : self->locked         ? @"Locked"
                         : !l.open              ? @"Open palm"
                         : self->map.hover >= 0 ? names[self->map.hover]
                                                : @"Open";
        NSString *right = !r.ok                     ? @"Raise hand"
                          : self->drag              ? @"Dragging"
                          : self->scrolling         ? @"Scrolling"
                          : self->waiting           ? @"Pinched"
                          : r.gap < 0               ? @"Show fingers"
                          : r.gap < .32             ? @"Pinch"
                          : r.shaka                 ? @"🤙 Handy"
                          : contact(r) == 3         ? @"Scroll pose"
                          : self->armed             ? @"Moving"
                          : self->map.selected >= 0 ? @"Open fingers"
                                                    : @"Ready";
        if (r.peace)
          right = @"✌️ Find fields";
        if (self->voice != Idle)
          right = self->voice == Speaking ? @"Speak →"
                  : self->voice == Review ? @"Review →"
                                          : @"Waiting";
        v.left = [@"LEFT   ·   " stringByAppendingString:left];
        v.right = [@"RIGHT   ·   " stringByAppendingString:right];
        v.needsDisplay = YES;
      }
      if (pixels)
        CGImageRelease(pixels);
    });
  }
}
- (void)test {
  NSMutableSet *colors = [NSMutableSet set];
  for (int i = 0; i < 5; i++) {
    assert(fingerName(i).length > 0);
    [colors addObject:fingerColor(i)];
  }
  assert(colors.count == 5);
  puts("Five distinct finger colors verified.");
  RoleFilter f = {0};
  Roles role;
  VNChirality L = VNChiralityLeft, Rt = VNChiralityRight, U = VNChiralityUnknown;
  for (int i = 0; i < 3; i++)
    role = resolve(&f, L, Rt, NO, 1 + .03 * i);
  assert(role.index[0] == 0 && role.index[1] == 1);
  // Reversing observation order, crossing the center and sharing a side.
  for (int i = 0; i <= 10; i++) {
    CGPoint physicalLeft = P(.1 + .08 * i, .5), physicalRight = P(.75 - .04 * i, .6);
    CGPoint pts[] = {physicalRight, physicalLeft};
    role = resolve(&f, Rt, L, NO, 1.1 + .03 * i);
    assert(role.index[0] == 1 && role.index[1] == 0);
    assert(CGPointEqualToPoint(pts[role.index[0]], physicalLeft) &&
           CGPointEqualToPoint(pts[role.index[1]], physicalRight));
  }
  role = resolve(&f, Rt, Rt, NO, 1.44);
  assert(role.index[0] < 0 && role.index[1] < 0);
  role = resolve(&f, U, U, NO, 1.47);
  assert(role.index[0] < 0 && role.index[1] < 0);
  role = resolve(&f, L, U, NO, 1.5);
  assert(role.index[0] < 0);
  for (int i = 0; i < 3; i++)
    role = resolve(&f, L, U, YES, 2 + .03 * i);
  assert(role.index[0] < 0 && role.index[1] == 0);
  assert(mapPoint(P(.2, .5)).x == 25 && mapPoint(P(.8, .5)).x == 385);
  puts("Hand identity, ordering, ambiguity, reversal and map checks passed.");
  map = [Board new];
  map.selected = 1;
  pos = mid(native[1]);
  Hand h = {YES, YES, {.7, .5}, .8, .8, .8, .8};
  for (int i = 0; i < 6; i++)
    [self right:h time:1 + i * .03];
  h.xy.x += .06;
  [self right:h time:1.2];
  assert(motions && pos.x > mid(native[1]).x);
  h.gap = .2;
  [self right:h time:1.24];
  [self right:h time:1.28];
  h.gap = .8;
  [self right:h time:1.34];
  assert(clicks == 1 && !drag);
  h.gap = .2;
  for (int i = 0; i < 12; i++) {
    h.xy.y += .005;
    [self right:h time:1.4 + i * .05];
  }
  assert(drag && clicks == 2);
  [self right:(Hand){0} time:2.4];
  assert(!drag);
  h.gap = .8;
  h.scroll = .2;
  assert(contact(h) == 2);
  h.ring = .23;
  assert(contact(h) < 0);
  h.ring = .8;
  h.scroll = .8;
  assert(contact(h) == 0);
  assert(shakaShape(1.7, 1.1, .88, 1.55, .72, -.4, -.3, -.3, .6));
  assert(!shakaShape(1.7, 1.1, .88, 1.55, .72, .49, .52, .46, .6));  // open hand
  assert(!shakaShape(1.7, 1.1, .88, 1.55, .72, -.4, -.3, -.3, .20)); // pinch
  assert(!shakaShape(.9, 1.1, .88, .85, .22, -.4, -.3, -.3, .6));    // thumbs up
  assert(!shakaShape(1.7, 1.1, .88, 1.55, .72, -.4, .4, -.3, .6));
  assert(holdProgress(1, 1.39) < 1 && holdProgress(1, 1.41) == 1);
  started = allowInput = YES;
  h.scroll = .19;
  for (int j = 0; j < 12; j++)
    [self frame:(Hand){0} right:h time:now()];
  assert(voice == Idle && !voiceHold && clicks == 2);
  h.scroll = .8;
  puts("Shaka, pinch rejection and hold threshold passed.");
  voice = Speaking;
  phaseAt = 3;
  for (int j = 0; j < 7; j++) {
    h.xy.x = .75 - j * .06;
    [self voiceFrame:h time:4 + j * .04];
  }
  assert(voice == Speaking && testEnters == 0);
  for (int j = 0; j < 7; j++) {
    h.xy.x = .25 + j * .06;
    [self voiceFrame:h time:5 + j * .04];
  }
  assert(voice == Pasting && !testEnters);
  for (int j = 0; j < 7; j++) {
    h.xy.x = .25 + j * .06;
    [self voiceFrame:h time:6 + j * .04];
  }
  assert(voice == Pasting && !testEnters);
  remote = YES;
  pasteAt = 6.5;
  [self voiceFrame:h time:8];
  assert(voice == Review && !testEnters);
  for (int j = 0; j < 7; j++) {
    h.xy.x = .54 + j * .06;
    [self voiceFrame:h time:9 + j * .04];
  }
  assert(voice == Review && !testEnters);
  [self voiceFrame:(Hand){0} time:10];
  for (int j = 0; j < 6; j++) {
    h.xy.x = .25 + j * .06;
    if (voice != Idle)
      [self voiceFrame:h time:11 + j * .04];
  }
  assert(voice == Idle && testEnters == 1);
  voice = Review;
  [self manual];
  assert(voice == Idle && testEnters == 1);
  remote = NO;
  puts("Handy workflow, ambiguous touch, reverse swipe, paste wait, review, second swipe and "
       "cancellation passed.");

  for (int k = 0; k < 5; k++) {
    assert(nearest(mid(tiles[k])) == k);
    map.selected = k;
    [self move:P(-9000, 9000)];
    assert(CGRectContainsPoint(native[k], pos));
  }
  printf("Map, movement, click, drag, release and bounds passed. LanHop=%d\n", connected());
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    signal(SIGPIPE, SIG_IGN);
    NSApplication *a = NSApplication.sharedApplication;
    Driver *d = [Driver new];
    if (argc == 4 && !strcmp(argv[1], "--test-peer")) {
      simulated = YES;
      if (!mapSetup())
        return 1;
      d->fixturePID = atoi(argv[2]);
      if (d->fixturePID <= 0)
        return 2;
      int k = atoi(argv[3]);
      if (k != 3 && k != 4)
        return 3;
      d->map = [Board new];
      d->map.selected = k;
      d->remote = YES;
      d->pos = mid(native[k]);
      [d findFields];
      double deadline = now() + 6;
      BOOL selected = NO;
      while (now() < deadline && !d->peerTestDone) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.025]];
        if (!selected && d->overlay.items.count == 2) {
          selected = YES;
          d->overlay.choice = 1;
          [d sendPicker:@"s1"];
          Hand h = {YES, YES, {.4, .45}, .85, .8, .9, 1};
          [d pickFrame:h time:now()];
          h.gap = .15;
          for (int i = 0; i < 3; i++)
            [d pickFrame:h time:now()];
        }
      }
      fprintf(stderr, "Fixture: remote focus=%d clicks=%d\n", d->peerTestOK, clicks);
      return d->peerTestOK && clicks == 0 ? 0 : 1;
    }
    if (argc == 3 && !strcmp(argv[1], "--test-scan")) {
      simulated = YES;
      int pid = atoi(argv[2]);
      if (pid <= 0)
        return 2;
      double start = now();
      NSArray<Box *> *list = scanFields(CGDisplayBounds(CGMainDisplayID()), pid);
      fprintf(stderr, "Scan test found %lu editable fields in %.0f ms\n", (unsigned long)list.count,
              (now() - start) * 1000);
      if (list.count != 2)
        return 1;
      assert(boxAt(list, mid(list[0].rect)) == 0 && boxAt(list, mid(list[1].rect)) == 1);
      d->overlay = [[Highlights alloc] initWithFrame:R(0, 0, 1470, 956)];
      d->overlay.items = list;
      d->overlay.screenRect = CGDisplayBounds(CGMainDisplayID());
      d->overlay.choice = 0;
      d->pickUntil = now() + 10;
      d->pickPoint = mid(list[0].rect);
      d->map = [Board new];
      d->map.selected = -1;
      d->pickScreen = 0;
      Hand h = {YES, YES, {.4, .45}, .85, .8, .9, 1};
      double t = now();
      [d pickFrame:h time:t];
      h.xy.y += .016;
      [d pickFrame:h time:t + .03];
      assert(d->overlay.choice == 1 && clicks == 0);
      h.gap = .15;
      for (int j = 0; j < 3; j++)
        [d pickFrame:h time:t + .06 + j * .03];
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.20]];
      if (clicks != 1 || !CGRectContainsPoint(list[1].rect, d->pos))
        return 3;
      fprintf(stderr, "Pinch selected field 2, one simulated click in bounds.\n");
      return 0;
    }
    if (argc == 3 && !strcmp(argv[1], "--test-focus")) {
      simulated = YES;
      int pid = atoi(argv[2]);
      if (pid <= 0 || pid != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier)
        return 2;
      d->map = [Board new];
      d->map.selected = 0;
      d->pos = P(1000, 700);
      [d chooseVoiceTarget];
      BOOL ok =
          d->reuseFocus && d->targetPID == pid && [d->targetField isEqual:fieldAtFocus()] && clicks == 0;
      fprintf(stderr, "External field recognized and preserved=%d clicks=%d\n", ok, clicks);
      return ok ? 0 : 1;
    }
    if (argc > 1 && !strcmp(argv[1], "--test")) {
      simulated = YES;
      if (!mapSetup())
        return 1;
      [d test];
      return 0;
    }
    [a setActivationPolicy:NSApplicationActivationPolicyRegular];
    a.delegate = d;
    [a run];
    return 0;
  }
}
