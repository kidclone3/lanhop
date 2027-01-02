// Run on a configured Mac with a paired Ubuntu receiver.
import Foundation

@main
struct ReconnectCheck {
    static func main() async {
        guard let receiver = Reconnect.configured() else { fatalError("Missing SSH peer") }
        if CommandLine.arguments.contains("--request") {
            let accepted = await receiver.request()
            print("Request accepted:", accepted)
            precondition(accepted)
        } else {
            print(await receiver.retry())
            precondition(receiver.connected())
        }
    }
}
