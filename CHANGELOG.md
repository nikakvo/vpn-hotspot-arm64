# Changelog

## 1.3

VPN Hotspot no longer waits for nothing on newer Android versions.

* **Fixed: a needless 6 second wait when the hotspot works without a VPN** - Android can keep separate network rules for single apps, seen on Android 17. The module took them for a VPN change that was not finished, waited 6 seconds and wrote a warning to the log. Connected devices were blocked during that time, nothing leaked

---

## 1.2

VPN Hotspot stops only its own processes.

* **Fixed: uninstalling the module could stop a process of another program** - Android gives the number of an ended process to another program, and the module trusted the number it had noted for its watchdog. Now every process is checked before it is stopped: it must belong to VPN Hotspot. The routing and the kill switch were not affected
* **Fixed: another program could be taken for the module's watchdog** in the status

---

## 1.1

VPN Hotspot now sleeps while nothing changes.

* **Far less CPU in the background** - up to 1.0-r19 the module checked everything every 10 seconds, also with the hotspot off. Now the system tells it when something changed (hotspot, VPN, WG Shield, firewall, settings) and it sleeps in between. On the test phone, with the screen off, its use went from about 5 % of one CPU core to less than 0.1 % with the hotspot off, and from about 7.5 % to 0.9 % with it on
* **A new hotspot is still blocked at once** and goes through the VPN about 2 seconds later. Rules that something else removed are put back within seconds
* **Fixed: short interruptions for hotspot devices** when WG Shield was turned off by you and the phone's network changed
* **Fixed: a needless wait of 6 seconds and a false warning in the log** when the hotspot was turned off
* **Fixed: the log is trimmed while the phone runs**, not only at boot
* **Fixed: no helper processes stay behind** when the module stops, and its files can no longer be changed by other programs
* **Dashboard > Watchdog > Network events** shows whether the module acts on changes. Where the phone does not report them, it checks every 10 seconds as before

---

## 1.0-r19

One phone Back leaves Help.

* **One phone Back leaves Help** - the contents and the links to other sections no longer add steps to the phone's Back, however many sections you opened
* The module's scripts are unchanged

---

## 1.0-r18

Outside links open in your browser, and the WebUI loads nothing from the internet.

* **Outside links open in your browser instead of inside the WebUI, where a site could reach the root manager's bridge (it runs commands as root)**: DNS Test and Leak Test. They open in the app set to open that address (usually your browser); Back returns to the WebUI, still open
* **The WebUI and Help load nothing from the internet** - the Google web font is gone (it sent a request to Google on every open); the text uses the phone's own monospace font
* **Help reads better on the phone** - table rows are stacked (the name on top, its text under it at full width, no more sideways scrolling), every example command sits in a box with its own **COPY** button (only that one command is copied, never its comment), and an arrow at the bottom right jumps back to the top
* **Help ‹ BACK returns to the dashboard** also after a jump through the contents (it went back only to the top of Help)
* The module's scripts are unchanged

Tested on Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU): DNS Test and Leak Test open in Chrome and Back returns to the WebUI, no request to Google when the WebUI opens.

---
## 1.0-r17

No more Quad9, and quiet reboots.

* **Client DNS fallback is Cloudflare `1.1.1.1` by default** (was Quad9 `9.9.9.9`) - Quad9 stops answering in some countries (France from 24 November 2026). The fallback is used only when no local resolver takes the DNS (DNSCrypt Proxy missing or paused) and is always reached through the tunnel. An update changes a saved Quad9 address to `1.1.1.1` once (the installer says so); any other address you set stays
* **WebUI → Settings → Client DNS fallback**: Cloudflare / Google / Other (was Quad9 / Cloudflare / Other)
* **Detect a dead tunnel** pings 1.1.1.1, then 8.8.8.8 (was 9.9.9.9), still only through the tunnel
* **No more warnings in the log during a reboot** - a rebuild that ran while Android was taking tethering apart logged *"iptables-restore (IPv4) failed - retrying"*. The watchdog now notices the shutdown, stays quiet and stops
* **A text field no longer hides under the keyboard** - the DNS fallback *Other* field near the bottom of Settings was covered by the on-screen keyboard; the page now scrolls it into view
* Help: DNS fallback, dead tunnel check

Tested on Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU), with WG Shield 2.8 and DNSCrypt Proxy 2.1.20-r4: hotspot laptop through WG Shield, DNSCrypt Proxy paused (devices' DNS via 1.1.1.1 through the tunnel, Cloudflare in the DNS leak test) and resumed, kill switch while the tunnel did not answer, the Settings field above the keyboard, a reboot with the hotspot on.

---
## 1.0-r16

LAN Cloak joins the networking set.

* **LAN Cloak row** in Dashboard → Networking set: shows whether [LAN Cloak Arm64](https://github.com/nikakvo/lan-cloak-arm64) is installed and what it does right now (cloaked, off, error, disabled). It only reads LAN Cloak's status - nothing changes in how hotspot devices are routed. LAN Cloak works on the phone's own Wi-Fi connection, so hotspot devices are not covered by it, as the row says
* Help → *With the other modules of the set* and the README describe the five modules
* **WebUI opens quickly every time** - after closing and quickly reopening it, the page could wait several seconds before showing anything. The root manager sometimes drops the page's very first command; the page now asks again after a moment instead of waiting for the lost answer
* Texts use plain hyphens throughout

---

## 1.0-r15

One folder for everything, and works with WG Shield 1.0-r4.

* **One folder.** The module used to keep four things in `/data/adb` (`vpn-hotspot.conf`, `vpn-hotspot.log`, `vpn-hotspot-state/`, `vpn-hotspot-last-source`). Now there is only `/data/adb/vpn-hotspot/` with `settings.conf`, `last-source`, `logs/` and `state/`. The update moves everything at the first boot and keeps any change made between flashing and rebooting
* **WG Shield 1.0-r4** keeps its status file in `/data/adb/wg-shield/state/`. VPN Hotspot reads it there and still at the old place, so devices go through WG Shield's tunnel with any version of it
* `ctl.sh log` refuses anything that is not a number of lines (or `clear`)
* README: banner; command-line examples use the full form `su -c '/system/bin/sh …/ctl.sh …'`

Tested in network namespaces with real iptables (mksh and busybox): devices through an Android VPN and through WG Shield (status file at the new and the old place), kill switch, WG Shield turned off by the user, migration from 1.0-r14, uninstall.

---

## 1.0-r14

**Module**
- New card banner in the root manager (SukiSU-Ultra and other managers that support module banners).

No functional changes - hotspot and USB-tethering routing through the VPN, the kill switch and the WebUI work exactly as in 1.0-r13. Updating is optional.

---

Tested on Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), kernel [GKI_Kernel_SukiSU](https://github.com/nikakvo/GKI_Kernel_SukiSU), with WireGuard (kernel backend) and v2rayNG. Part of a set with DNSCrypt Proxy Arm64, ipset-arm64 and WG Shield Arm64.

## 1.0-r13

Works with WG Shield Arm64 - the kernel WireGuard module of the same set.

* **WG Shield's tunnel is used for hotspot devices.** WG Shield runs WireGuard without an app and without Android's VPN, so the VPN rules this module reads do not name it. It now reads WG Shield's status file instead and routes devices through its tunnel (`wgs0`) whenever it reports *up* - also after a server switch there, which ends devices' open connections once so they reopen through the new server
* **Your choice, not a failure.** When you turn WG Shield off or pause it, devices go direct like the phone. The kill switch still holds when its tunnel fails (connecting, no handshake) or when a VPN app drops - a VPN app cannot tell a crash from being closed, so it is always treated as a failure. The rule applies only when WG Shield was the VPN devices used last (remembered across reboots)
* **Dashboard:** the route shows the WG Shield tunnel's name, the banner says *Hotspot devices use WG Shield · tunnel* or *WG Shield is off - devices use your connection directly*; the networking set has a WG Shield row. Manager status: *Hotspot via WG Shield · tunnel* / *Direct (WG Shield off)*
* A VPN app connected while WG Shield is on still wins: WG Shield pauses itself and that app's VPN is used, as before
* **Look:** the title has no colour fringes any more, and the moving line of the route no longer stops for a moment while the page refreshes
* Status keys `vpn_source`, `wgs_tunnel`, `wgs_direct`; poll keys `wgshield`, `wgshield_state`

## 1.0-r12

First release. Devices on your hotspot (Wi-Fi, USB, Bluetooth) go through the phone's VPN.

* **Routing through any VPN** - detected from Android's own VPN rules, both the root WireGuard kind (all users) and `VpnService` apps such as v2rayNG, Proton VPN or OpenVPN that leave their own uid out (split rules); reconnects (new routing table) and server switches (new interface) are followed in about 2 seconds
* **Kill switch** (on by default) - no VPN → devices get no internet, rejected at once instead of hanging
* **Dead tunnel detection** - sending into the VPN for 20 s with nothing coming back triggers one ping through the tunnel; no answer and the VPN counts as down until it answers again
* **No leak window** - a guard rule blocks devices while rules are rebuilt, and a new hotspot is blocked from its first packet until it is routed
* **Old connections ended** - when the tunnel takes over after devices went out directly, or the VPN switches server, devices' open connections are closed so they reopen through the current tunnel (Android's tether offload, and VPN servers that all give the same inside address, would otherwise keep them on the old path); a small static helper, `bin/vhs-ctflush`, source in `src/`
* **IPv6 not forwarded**, **TCP MSS** follows the tunnel's MTU
* **Client DNS** - handled by DNSCrypt Proxy when present (its queries go through the VPN); otherwise sent to a fallback server (Quad9 by default) through the tunnel
* **Works with DNSCrypt Proxy and ipset** - the firewall order DNSCrypt → ipset → tunnel → Android is kept and checked on every pass
* **Plays well with Android and VPN apps** - tables are read with `iptables-save` (no firewall lock), all changes go in one `iptables-restore` per family, and the watchdog waits for network-event bursts to settle; WireGuard's `wg-quick`, which does not wait for the lock, no longer fails with "wg-quick returned 4 / 124"
* **WebUI** - route strip, exit address on demand, live protection checks, devices, settings (applied in the background, the page never freezes), log, help
* **CLI** - `ctl.sh status | set | clients | exitip | sync | log | diag`

### Development builds (tested on device, not published)

* r1 – r2: first routing core; replaced dozens of separate iptables calls per event with one `iptables-restore` and a settle delay after the phone showed netd timing out while WireGuard switched
* r3 – r4: WebUI; cyberpunk yellow theme; waits for netd when a VPN is half removed
* r5: table checks without the firewall lock (`iptables-save`) - WireGuard failed when any process held it
* r6: settings applied by the watchdog in the background (no WebUI freeze)
* r7: a VPN that is already up is taken at once, even with stale netd rules
* r8: dead tunnel detection; old direct connections ended when the tunnel takes over
* r9: VPN shown while the hotspot is off; exit check names the live tunnel; WebUI root bridge detection made robust
* r10: release candidate
* r11: `VpnService` VPNs (v2rayNG, …) were not recognised - their VPN rule leaves the app's own uid out; detection now covers any split rule, checked against netd's VPN return rule
* r12: VPNs without a `default` route (v2rayNG "bypass LAN", OpenVPN `0.0.0.0/1 + 128.0.0.0/1`) accepted; all client connections ended on a server switch; Help: guests with Private DNS
