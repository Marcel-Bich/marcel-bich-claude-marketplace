#!/bin/sh
# credo remote bridge mailbox - host firewall for the mailbox's Docker network.
#
# Run on the always-on device as root, after `docker compose up` (Docker creates the
# DOCKER-USER chain) and again after every reboot (Docker does not keep these rules; use the
# device's boot task scheduler). Usage: docker-user-firewall.sh apply | remove | status
#
# What it does (IPv4; the compose network has no IPv6): traffic from the mailbox subnet
#   - to private, link-local, CGNAT (tailnet) and multicast ranges is dropped (FORWARD, via
#     DOCKER-USER): no LAN, no other containers' networks, no tailnet IPs over the LAN;
#   - to the device itself (its LAN address, the Docker gateway) is dropped (INPUT): no SMB,
#     no web UI, no other host service;
#   - to the public internet is allowed: Tailscale control and DERP, api.github.com (wake).
#     iptables cannot limit by host name, so other public hosts stay reachable too.
# DNS: Docker's embedded resolver forwards the containers' queries with the container's
# source address, so a LAN resolver (router, the device itself) is dropped like any other
# LAN target. compose.yaml therefore sets public resolvers (1.1.1.1, 9.9.9.9), which this
# script leaves reachable. Replies to connections the containers started are not affected.
# Check with `status` and test from the bridge container (see peer-remote.md).
set -eu

# must match networks.credo-mailbox in compose.yaml (change both if the subnet collides
# with another Docker network on the device)
SUBNET="172.31.232.0/24"
CHAIN="CREDO-MAILBOX"
BLOCK="0.0.0.0/8 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10
198.18.0.0/15 224.0.0.0/4 240.0.0.0/4"

remove() {
    while iptables -D DOCKER-USER -s "$SUBNET" -j "$CHAIN" 2>/dev/null; do :; done
    while iptables -D INPUT -s "$SUBNET" -j DROP 2>/dev/null; do :; done
    iptables -F "$CHAIN" 2>/dev/null || true
    iptables -X "$CHAIN" 2>/dev/null || true
}

apply() {
    iptables -L DOCKER-USER -n >/dev/null 2>&1 || {
        echo "no DOCKER-USER chain: start Docker (docker compose up) first" >&2
        exit 1
    }
    remove
    iptables -N "$CHAIN"
    iptables -A "$CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
    for net in $BLOCK; do
        iptables -A "$CHAIN" -d "$net" -j DROP
    done
    iptables -A "$CHAIN" -j RETURN
    iptables -I DOCKER-USER 1 -s "$SUBNET" -j "$CHAIN"
    iptables -I INPUT 1 -s "$SUBNET" -j DROP
    echo "credo mailbox firewall applied for $SUBNET"
}

case "${1:-status}" in
    apply) apply ;;
    remove) remove; echo "credo mailbox firewall removed" ;;
    status)
        iptables -S "$CHAIN" 2>/dev/null || echo "chain $CHAIN missing (not applied)"
        iptables -S DOCKER-USER 2>/dev/null | grep -- "-j $CHAIN" || echo "DOCKER-USER: no jump"
        iptables -S INPUT | grep -- "-s $SUBNET" || echo "INPUT: no drop for $SUBNET"
        ;;
    *) echo "usage: $0 apply | remove | status" >&2; exit 2 ;;
esac
