# nftables cheatsheet

## Packet path

```
to this machine:       prerouting (dnat) → input
through this machine:  prerouting (dnat) → forward → postrouting (snat)
from this machine:     output → postrouting (snat)
```

`forward` sees the packet after DNAT, so match the internal IP and port there.

Each name is a hook: a point in the kernel where your chains can check or change the packet. Which hooks a packet meets depends on where it is going:

| Hook | When | Used for |
|---|---|---|
| `prerouting` | just arrived, destination not decided yet | `dnat` |
| `input` | it is for this machine | protecting this machine |
| `forward` | it is for another machine | deciding what may pass through |
| `output` | this machine created it | limiting outgoing traffic, rarely needed |
| `postrouting` | about to leave | `snat`, `masquerade` |

After `prerouting`, the kernel looks at the destination IP. If it belongs to this machine, the packet goes to `input`, otherwise to `forward`. It never goes to both, so:

- Opening a port in `input` does nothing for forwarded traffic, and the other way round.
- A port-forwarded packet skips `input`. `dnat` changed its destination to another machine, so 8080 doesn't need opening there.
- Traffic the gateway creates itself skips `prerouting`. Testing a port forward from the gateway won't work, so test from outside.

A hook without a chain lets everything through. That is why the basic server has no `output` chain.

## 1. Basic server

`/etc/nftables.conf`:

```nft
flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;

        ct state established,related accept       # replies
        iif lo accept                             # localhost
        meta l4proto { icmp, ipv6-icmp } accept   # ping, IPv6 needs this
        tcp dport { 22, 80, 443 } accept          # your services
    }
}
```

- Without `flush ruleset`, every `nft -f` appends the same rules again.
- It also wipes rules added by Docker, fail2ban and similar tools. Restart those after applying.

### What the baseline rules do

`policy drop` drops everything, and each rule lets one kind of traffic back in. Rules are checked top to bottom, and the first `accept` ends the check in that chain.

**`ct state established,related accept`: let replies in**

`ct` is connection tracking: the kernel remembers which connections exist.

- `established`: the connection has already seen traffic both ways, like the answer to your `curl`.
- `related`: a new packet tied to an existing connection, like an ICMP "host unreachable" error.
- Strangers don't get in: their first packet is `new`, so it needs its own rule, like `tcp dport 22 accept`.
- It goes first because most packets match it.

**`iif lo accept`: let the machine talk to itself**

`lo` is loopback (`127.0.0.1` and `::1`). Without this, local connections break, like an app reaching Postgres on `localhost:5432`.

**`meta l4proto { icmp, ipv6-icmp } accept`: let ping and network control messages in**

- `meta l4proto` is the protocol inside the IP packet (TCP, UDP, ICMP...), and `{ a, b }` means "any of these".
- IPv4 uses it mostly for ping and diagnostics. IPv6 needs it to find other machines and the router, so blocking it breaks IPv6.

**Example**

| Incoming packet | Result |
|---|---|
| Reply to your `curl` | accepted by `ct state` |
| App connecting to `localhost:5432` | accepted by `iif lo` |
| Someone pings you | accepted by `meta l4proto` |
| New SSH connection | accepted by the `tcp dport` rule |
| Stranger tries port 3306 | no match, **dropped** |

### `iif` vs `iifname`

Both match the incoming interface. `oif` and `oifname` do the same for the outgoing one.

| | `iif` | `iifname` |
|---|---|---|
| Compares | interface index (a number) | interface name (a string) |
| Looked up | once, when the rule loads | for every packet |
| Interface must exist at load | yes, or the whole file fails to load | no |
| Interface deleted and recreated | rule stops matching | still works |
| Wildcards (`"wg*"`) | no | yes |

Use `iif` for `lo`, which always exists, and `iifname` for everything else. With `iif "wg0"`, if the firewall loads at boot before WireGuard starts, the load fails and you have no firewall rules at all.

## 2. Router or VPN gateway

The basic server plus WireGuard, forwarding and NAT. Full `/etc/nftables.conf`:

```nft
flush ruleset

table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;

        ct state established,related accept
        iif lo accept
        meta l4proto { icmp, ipv6-icmp } accept
        tcp dport 22 accept
        udp dport 51820 accept                # WireGuard
    }

    chain forward {
        type filter hook forward priority filter; policy drop;

        ct state established,related accept
        iifname "wg0" oifname "eth0" accept   # VPN → internet
        ct status dnat accept                 # anything port-forwarded below
    }
}

table ip nat {
    chain prerouting {
        type nat hook prerouting priority dstnat;
        iifname "eth0" tcp dport 8080 dnat to 10.200.0.2:80
    }

    chain postrouting {
        type nat hook postrouting priority srcnat;
        ip saddr 10.200.0.0/24 oifname "eth0" masquerade
        # static public IP? use instead: snat to 203.0.113.10
    }
}
```

Turn on forwarding, or none of this routes:

```bash
echo 'net.ipv4.ip_forward=1' | sudo tee /etc/sysctl.d/99-forward.conf
sudo sysctl --system
```

### What the `forward` chain does

`input` is for packets to this machine. `forward` is for packets passing through it to another one.

- `ct state established,related accept`: replies, in both directions. The other rules only need to allow the first packet.
- `iifname "wg0" oifname "eth0" accept`: VPN clients can open connections to the internet. The internet can't open connections to them.
- `ct status dnat accept`: connections that `prerouting` port-forwarded. A new port forward needs no extra rule here.

Everything else is dropped, including one VPN client reaching another (`wg0` to `wg0`).

### What the `nat` chains do

They rewrite addresses. They don't decide what is allowed, `forward` does.

**`prerouting`: change the destination (DNAT)**

`iifname "eth0" tcp dport 8080 dnat to 10.200.0.2:80` sends whatever arrives on port 8080 to the internal web server. It runs before routing, because the new destination decides where the packet goes.

**`postrouting`: change the source (SNAT)**

`ip saddr 10.200.0.0/24 oifname "eth0" masquerade` replaces the client's private IP with the gateway's own. Without it, replies can't come back, because private IPs aren't routed on the internet. It runs last, once the outgoing interface is known.

Only the first packet of a connection goes through these chains. The kernel remembers the change, applies it to the rest, and reverses it on replies, so you never write a rule for the way back.

**Example: VPN client opens a website**

| Step | Source | Destination |
|---|---|---|
| Arrives on `wg0` | `10.200.0.2` | `93.184.216.34:443` |
| `forward` accepts it (`wg0` to `eth0`) | `10.200.0.2` | `93.184.216.34:443` |
| `postrouting` masquerades it | `203.0.113.10` | `93.184.216.34:443` |

**Example: someone opens your port 8080**

| Step | Source | Destination |
|---|---|---|
| Arrives on `eth0` | `198.51.100.7` | `203.0.113.10:8080` |
| `prerouting` rewrites it | `198.51.100.7` | `10.200.0.2:80` |
| `forward` accepts it (`ct status dnat`) | `198.51.100.7` | `10.200.0.2:80` |

The web server must send its replies back through the gateway. Over WireGuard, that means `AllowedIPs = 0.0.0.0/0` for the gateway on that peer. Otherwise port forwarding looks right but hangs.

## 3. Which NAT?

| I want to... | Use |
|---|---|
| Share internet, public IP changes | `masquerade` |
| Share internet, public IP is fixed | `snat to <public-ip>` |
| Expose an internal service | `dnat to <internal-ip>:<port>` |

Ask who starts the connection:

- **Inside machines going out:** change the source, in `postrouting`, with `masquerade` or `snat`. Pick one.
- **Outside machines coming in:** change the destination, in `prerouting`, with `dnat`.

A gateway often needs both, like the config above.

**`masquerade` vs `snat`**

Both put the gateway's IP in place of the private one. They differ in where that IP comes from:

- `masquerade` uses whatever IP the outgoing interface has now. Use it for home connections, DHCP, or when unsure.
- `snat to 203.0.113.10` uses the IP you wrote. It does slightly less work, and lets you choose when the gateway has several IPs. If the public IP changes, it breaks until you edit the rule.

On a cloud VM, the public IP is usually not on the interface: `ip addr` shows a private one, and the provider translates it. Use `masquerade`, or `snat` to that private IP, not to the public one.

**`dnat`**

- The port can change on the way: 8080 outside, 80 inside.
- It only redirects. `forward` must still allow the packet, which `ct status dnat accept` does.
- It makes the service public. To limit who can reach it, add the allowed source to the rule: `ip saddr 198.51.100.0/24`.

## 4. Commands

```bash
sudo nft -c -f /etc/nftables.conf      # check
sudo nft -f /etc/nftables.conf         # apply
sudo nft list ruleset                  # show
sudo systemctl enable nftables         # load at boot

# temporary rule, gone after reload
sudo nft add rule inet filter input tcp dport 8443 accept
sudo nft -a list chain inet filter input             # find its handle
sudo nft delete rule inet filter input handle 12     # remove it
```

**Changing the firewall: edit the file, check, apply**

- `nft -c -f`: `-f` reads a file, `-c` only checks it. It catches typos, not wrong logic: a file that forgets SSH passes.
- `nft -f`: applies the whole file at once. If any line is wrong, nothing changes and the old rules stay.
- `nft list ruleset`: shows what the kernel is running now, which can differ from the file.
- `systemctl enable nftables`: loads the file at boot. It changes nothing now. Without it, a reboot leaves you with no firewall.

The path is for Debian and Ubuntu. On RHEL and Fedora, the service reads `/etc/sysconfig/nftables.conf`.

**Temporary rules: for quick tests**

`nft add rule inet filter input tcp dport 8443 accept` reads as: family `inet`, table `filter`, chain `input`, then the rule.

- It works immediately but lives only in memory. A reload or reboot removes it, so put it in the file to keep it.
- `add` puts the rule at the end of the chain, `insert` at the start. To block something an earlier rule accepts, use `insert`.
- Rules have no names, so you delete by handle, a number the kernel assigns. `-a` shows it as `# handle 12`. The 12 is an example, so look up yours first.
- Deleting an accept rule doesn't cut open connections. `ct state established` still lets them through.

## Don't lock yourself out

- Change the file and apply it whole. Typing a `policy drop` chain over SSH before its SSH rule cuts you off.
- After applying, keep the session open and test a login from a second terminal. If it fails, run `sudo nft flush ruleset` in the first one.
