# ADR-002: Plain http only on local networks

Status: accepted (2026-12-12), same rule as the Android client.

Home servers are usually reached over plain http on the LAN or through a VPN
(WireGuard, Tailscale). iOS App Transport Security cannot express "private IP ranges
and .lan names", so `Info.plist` allows arbitrary loads and the app enforces the rule
itself in `Addresses.cleartextAllowed`: http is accepted only for localhost, single-label
names, `.local`, `.lan`, `.home.arpa`, `.internal`, private and CGNAT IPv4 ranges and
local IPv6 ranges. Any other address must use https. The session token is sent only in
the `Authorization` header and kept in the Keychain (this device only). An expired session is renewed with
a refresh token (`Data/SessionRenewer.swift`), kept in the same place and sent only to
`/api/auth/refresh` of the server that issued it, once.
