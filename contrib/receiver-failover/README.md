# Ethernet preference for an Ubuntu receiver

This optional systemd override runs the existing receiver under its usual
service account. It expects a single paired Mac, the standard Linux config
directory, Python 3, ping, and LanHop at /usr/local/bin/lanhop.

Set LANHOP_PEER to the paired name, LANHOP_DOCK to the reserved wired
IPv4 address and LANHOP_WIFI to the usual wireless address. The supervisor
keeps the paired fingerprint and port. If both configured choices fail,
it also tries IPv4 results for the paired name with a .local suffix.
This requires the paired name to match the Mac’s local hostname and
multicast DNS to work on the receiver.

After two disconnected status checks three seconds apart, it tests alternate
addresses. On Wi-Fi, three successful wired pings and a TCP connection
trigger a return to Ethernet. A switch restarts the receiver process and
briefly interrupts input. The first address change saves peers.json.before-failover
next to peers.json. The service retains its last selected address across restarts.

Run tests from this directory with `python3 -B -m unittest`.
To install, copy 20-failover.conf.example to 20-failover.conf, edit the three
values, then run on Ubuntu with the receiver already paired:

```sh
sudo install -m 0644 failover.py /usr/local/lib/lanhop-failover.py
sudo install -D -m 0644 20-failover.conf /etc/systemd/system/lanhop.service.d/20-failover.conf
sudo systemctl daemon-reload
sudo systemctl restart lanhop.service
journalctl -u lanhop.service -n 15
```

To return to the stock receiver, remove only the 20-failover.conf override,
reload systemd and restart lanhop.service. It will use the last selected address.

## Manual reconnect from the Mac

The menu's Reload button uses the sharing LaunchAgent's Handy peer and SSH
alias. The SSH alias must work without prompts and have a known host key.
On Ubuntu, the following setup lets the SSH user signal a retry by touching
one file. Adjust the file owner for your SSH account and check the receiver
status path in the service unit before installing.

```sh
sudo install -d -m 0755 -o root -g root /var/lib/lanhop-reconnect
sudo install -m 0600 -o ubuntu -g ubuntu /dev/null /var/lib/lanhop-reconnect/request
sudo install -m 0644 lanhop-reconnect.service lanhop-reconnect.path /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now lanhop-reconnect.path
```

The Mac starts its sharing agent if needed. The Ubuntu unit checks the
receiver status again before restarting lanhop.service. Disable the trigger
with `sudo systemctl disable --now lanhop-reconnect.path`.
