---
name: studio-gauge-network
description: Diagnose this Mac’s local network with F1NCH. Use for its current uplink, Wi-Fi radio readings, IP configuration, DNS servers, interface packet counters, gateway latency, the route to Cloudflare, and on-demand internet speed tests.
---

# F1NCH network diagnostics

Run `scripts/network snapshot` from this skill folder for a timestamped passive reading. The helper locates F1NCH in the user’s Applications folder or /Applications. Set `F1NCH_APP` to select a different installed app bundle.

For a router latency or packet-loss question, use `scripts/network gateway`. It sends four echo requests to the current default router. For an internet path question, use `scripts/network trace`. That run sends one probe per hop on the IPv4 route to Cloudflare’s 1.1.1.1, up to twelve hops. Either check can be run from Network → Diagnostics in the app.

Use `scripts/network history` for previous completed speed tests without sending any traffic. For a fresh measurement requested by the user, run `scripts/network speed` once. F1NCH measures over HTTPS to Cloudflare, can transfer up to 242.1 MB of payload before protocol overhead, and saves each successful run locally. Report download/upload in decimal Mbps, idle and loaded HTTP response times and idle jitter in ms, plus the endpoint if relevant. A missing loaded response time indicates that the run did not observe a probe overlapping the transfer window. Check provider, endpoint and date before comparing rates. The app shows the measurements in Network → Speed Test and lists saved runs under History.

Read the interface names for IPv4 and IPv6 separately on mixed or tunneled connections. An associated Wi-Fi radio can coexist with an Ethernet default route. The radio transmit rate is a negotiated link rate in Mbit/s. The dashboard traffic chart shows measured bytes per second. Packet and error counts are cumulative for each interface. Compare two timestamped snapshots of the same interface to describe changes. A reset or lower counter invalidates the delta.

For a gateway check, `latencyMS` is the mean round-trip time and `jitterMS` its standard deviation. Distinguish zero replies from missing statistics. For a route trace, use `reached`, the ordered hops and the message. A silent hop can be followed by a responding hop. A successful route to this endpoint covers that IPv4 path at the measurement time.

Answer using the few readings that explain the observation. Missing SSID, noise or signal fields are possible under macOS privacy and driver restrictions. Local addresses and SSIDs can identify the network. Include them in shared reports only when relevant.
