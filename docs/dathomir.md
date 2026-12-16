# dathomir — OCI Always-Free VPS

`dathomir` is an aarch64-linux VPS running on
[Oracle Cloud Infrastructure](https://www.oracle.com/cloud/) (OCI) inside the
**Always Free** tier. It is provisioned with OpenTofu from the `infra/`
directory, boots an Oracle **platform image**, is converted to NixOS in place,
and joins your Tailscale tailnet. There is **no public IP** — all access goes
through Tailscale.

## Architecture

| Piece | Where |
|-------|-------|
| Host identity (hostname, ssh keys) | `hosts/dathomir/default.nix` |
| NixOS system | `hosts/dathomir/configuration.nix` (imported by `flake-parts/nixos.nix`) |
| Conversion (platform image → NixOS) | `scripts/dathomir-convert.sh` + `infra/dathomir-infect-import.nix` |
| OpenTofu infrastructure (`infra/` dir) | `infra/main.tf`, `providers.tf`, etc. |
| OCI / R2 secrets | `secrets/oci.yaml` |
| Remote state | Cloudflare R2 (`infra/backend.tf`) |

The NixOS configuration is small by design. It intentionally does **not** import
the home-server modules (`base.nix`, `common.nix`, `home-assistant`, …) —
`dathomir` is a general-purpose compute node, not a second home server. It also
no longer imports `virtualisation/oci-image.nix`, because there is no custom
image to boot. Its `fileSystems` describe the platform image's own partitions,
which `nixos-infect` keeps rather than repartitioning:

| Partition | Filesystem | Label | Mount |
|---|---|---|---|
| `sda1` | ext4 | `cloudimg-rootfs` | `/` |
| `sda16` | ext4 | `BOOT` | `/boot` |
| `sda15` | vfat | `UEFI` | `/boot/efi` |

The ESP is addressed by filesystem label because this image has no
`/dev/disk/by-partlabel` at all — an easy thing to get wrong and an unbootable
box to get wrong it.

## Why there is no custom image (Always Free forbids them)

The original design built a NixOS `qcow2`
(`.#packages.aarch64-linux.vps-image`), uploaded it to OCI Object Storage and
imported it as a **custom image** (`oci_core_image`, `source_type =
"objectStorageTuple"`). On an Always Free tenancy that can never work:

```text
Error: 400-QuotaExceeded, You have reached the maximum quota allowed for
custom-image-count in ocid1.tenancy.oc1..aaaaaaaa…
  Service: Core Image / Operation Name: CreateImage
```

Every `apply` from 2026-08-15 onward failed this way. The tenancy's compute limit
is the cause, not leftover images or a policy of ours:

```bash
# limit value: 0 (Always Free). The account itself is fine — A1 compute is intact.
oci limits value list --compartment-id <tenancy> \
  --service-name compute --all \
  --query 'data[?name==`custom-image-count` || name==`standard-a1-core-count`].[name,value]'
```

`oci limits quota list` is empty and there are no child compartments, so there is
nothing to loosen — and a quota policy cannot raise an Oracle-imposed service
limit anyway. Upgrading the tenancy to Pay As You Go would lift it; `dathomir`
deliberately stays free instead, and boots a **platform image**: platform images
are not counted against `custom-image-count`.

## How provisioning works

```text
just -f infra/justfile init              # once: remote state in R2
just -f infra/justfile apply-retry       # create the instance (Ubuntu platform image)
        │
        ▼  cloud-init: installs Tailscale, joins the tailnet as `dathomir`
   ubuntu@dathomir  ──────────────────────  reachable over the tailnet
        │
        ▼  just dathomir-convert         # operator-run, one command
   nixos-infect replaces the OS, keeping the platform image's
   partitioning, bootloader and Tailscale node identity
        │
        ▼  same command converges onto the flake config
   NixOS running `.#nixosConfigurations.dathomir`, root SSH over Tailscale
```

`nixos-infect` is pinned by revision *and* SHA-256 in
`scripts/dathomir-convert.sh`: it is fetched on the workstation, verified against
that hash, and only then copied to the host — nothing unverified is ever piped
into a root shell. It rewrites the root filesystem in place, which is why the
conversion is a
deliberate operator step rather than something cloud-init does unattended: if it
fails, the box stays Ubuntu and reachable, and re-running is one command. After
a successful conversion the instance is NixOS, and later changes are ordinary
deploys:

```bash
NHOST=dathomir just nixos-deploy dathomir
```

Before the pivot the script copies the Tailscale auth key out of
`/var/lib/tailscale/` into `/etc/nixos/` (`NIXOS_LUSTRATE` carries `/etc/nixos`
across and discards `/var`), and adds `var/lib/tailscale` to the preserve list so
the node keeps its identity — a single-use auth key would otherwise leave the
converted box unreachable. The NixOS side reads the key from
`/etc/nixos/tailscale-authkey`. Migrating that to sops-nix needs the host's age
key installed from 1Password first, so it is not wired up yet — and note
`secrets/dathomir.yaml` is currently empty, so that migration would add
`ts-auth-key` back rather than find it already there.

## infra/ (OpenTofu)

The `infra/` directory is a self-contained OpenTofu workspace:

| File | Purpose |
|------|---------|
| `providers.tf` | OCI provider config |
| `main.tf` | VCN, subnet, security list, instance, cloud-init (Tailscale auth key) |
| `variables.tf` | Always-Free-constrained inputs (shape, OCPUs, memory, AD/fault domain, platform image) |
| `backend.tf` | Remote state in R2 |
| `tofu-env.sh` | Decrypts `secrets/oci.yaml` and exports OCI + R2 vars for OpenTofu |
| `dathomir-infect-import.nix` | Module `nixos-infect` injects during the conversion |
| `terraform.tfvars.example` | Non-secret local config template |
| `justfile` | `just -f infra/justfile <recipe>` — OpenTofu workflow |

### Remote state (Cloudflare R2)

Terraform/OpenTofu state is stored remotely in the same R2 bucket as the Restic
backups (bucket key `infra/terraform.tfstate`). Initialize once with:

```bash
just -f infra/justfile init
```

`init` passes the backend config via credentials from `secrets/oci.yaml`. The
R2 bucket must exist before the first `init` — see the note in `infra/backend.tf`.

## Local (manual) workflow

You normally don't run this by hand — but the A1 capacity hunt usually means
running the retry loop until a free host appears:

```bash
# 1. One-time backend (R2 state) setup
just -f infra/justfile init

# 2. Plan
just -f infra/justfile tf plan

# 3. Apply, retrying across fault domains until capacity appears
just -f infra/justfile apply-retry

# 4. Convert the Ubuntu instance to NixOS (operator-run, over the tailnet)
just dathomir-convert

# 5. Inspect / destroy
just -f infra/justfile tf plan -destroy
just -f infra/justfile destroy
```

Each command runs inside the `infra` dev shell (`nix develop .#infra`) and
decrypts `secrets/oci.yaml` on the fly — the OCI private key is written to a
temp file and cleaned up on exit.

## GitHub Actions deploy

The `deploy-oci.yml` workflow still drives OpenTofu, but it no longer builds an
image (there is nothing to build: the instance boots a platform image and the
conversion is operator-run over the tailnet, which CI has no path into).

- **Trigger:** manual dispatch.
- **Jobs:** `plan`, then `apply` into the `oci-production` GitHub environment
  (set up any required reviewers there).
- **CI secrets:** `SOPS_AGE_KEY` decrypts `secrets/oci.yaml` in CI.

```bash
gh workflow run deploy-oci.yml -f apply=false   # plan only
gh workflow run deploy-oci.yml -f apply=true    # plan + apply
```

See [docs/deployment.md](deployment.md) for command details.

## Always-Free constraints

`infra/variables.tf` enforces the free envelope:

- Shape is locked to `VM.Standard.A1.Flex` (`ARM`).
- `instance_ocpus` ≤ **2** and `instance_memory_gbs` ≤ **12** (free-tier A1 caps).
- `assign_public_ip` defaults to `false` — access is **Tailscale-only**; don't
  expose a public IP/SSH.
- `custom-image-count` is **0**: Oracle-imposed, and now additionally pinned by
  the `always-free-envelope` quota policy below. No custom image can be created
  or imported, so never reintroduce `oci_core_image` here — boot a platform image
  instead.
- Only one availability domain exists (`FYEl:US-SANJOSE-1-AD-1` in
  `us-sanjose-1`), so `availability_domain_number` has nothing to bump to.

### Staying inside Always Free (and what would bill)

Upgrading does not end the free tier. Oracle's docs: *"Oracle doesn't charge for
Always Free resources after you upgrade, and will only charge you for resource
usage above the Always Free limits."* A 2 OCPU / 12 GB A1 instance is exactly the
Always Free compute allowance — Oracle meters it as **1,500 OCPU hours and 9,000
GB hours per month** for *all* tenancies (free or paid), which is 2 OCPU + 12 GB
running continuously.

There is no hard spend cap — OCI budgets send email alerts, they do not stop
spend — which is why the tenancy additionally carries a quota policy that caps
resource *quantities* (see [Guardrails in place](#guardrails-in-place)). Quotas
cannot cap a service they have no quota for, so that is near-total protection,
not a guarantee. What can actually bill, and the guard already in the repo:

| Billable if exceeded | Guard |
|---|---|
| A1 compute above 2 OCPU / 12 GB (metered hourly, so over-provisioning bills even if idle) | `lifecycle.precondition` in `main.tf` + the `variables.tf` validations refuse non-free shapes and sizes |
| Block volume above 200 GB total (the instance's boot volume is 50 GB) | none needed; one 50 GB boot volume |
| Object Storage above 10 GB Standard on a paid account | the image bucket is deleted and no custom image is created any more |
| Outbound data transfer above 10 TB/month | none; not reachable for this box |
| An unattached reserved public IP | `assign_public_ip = false` |

Oracle also documents reclaiming **idle** Always Free instances: a compute
instance is deemed idle if, over 7 days, 95th-percentile CPU, network and memory
utilisation are all under 20%. The Free Tier FAQ adds that accounts left idle for
30 days may be treated as abandoned. That matters for a general-purpose node
like dathomir, which is quiet by design — and it is reportedly not a concern on a
paid account.

### Guardrails in place

Two guardrails live in OCI rather than in this repo (there is no OpenTofu
resource for them; they were created with the OCI CLI):

- **Budget `Always-Free-Alert`** — 1 USD/month against the tenancy, with one
  alert rule that emails the account owner when *actual* spend reaches $1.
  Budgets only notify; they never block.
- **Quota policy `always-free-envelope`** — a hard cap at the free envelope, so
  over-provisioning *fails* instead of billing:

  ```text
  set compute-core quota standard-a1-core-count to 2 in tenancy
  set compute-memory quota standard-a1-memory-count to 12 in tenancy
  set block-storage quota total-storage-gb to 200 in tenancy
  set object-storage quota storage-bytes to 10737418240 in tenancy
  set compute quota custom-image-count to 0 in tenancy
  ```

  Two details to know before touching it. `standard-a1-core-count` is
  **AD-scoped**, so its value is *per availability domain* — 2 OCPU is exactly
  what dathomir requests, and a cap of 1 would block it. And the service families
  are not the limits-API service names: cores are in `compute-core`, memory in
  `compute-memory`, custom images in plain `compute`. Inspect, change or remove
  it with:

  ```bash
  oci limits quota list --compartment-id <tenancy> --output json
  oci limits quota update --quota-id <quota-ocid> --force --statements '[...]'
  oci limits quota delete --quota-id <quota-ocid>
  ```

  If a future change legitimately needs more than the free allowance, raise or
  delete this policy first — otherwise the API refuses with a quota error that
  looks unrelated to the change being made.

### "Out of host capacity" (A1 is frequently oversubscribed)

Free ARM capacity is scarce and shared, so `apply` usually fails first with:

```text
Error: 500-InternalError, Out of host capacity.
```

What actually helps, in order of effect:

1. **Persist.** Capacity is released in small, random windows and goes to
   whoever happens to be asking at that moment — the community scripts that
   solve this poll every 5-20 minutes for days at a time. `apply-retry` cycles
   the fault domains and stops on any non-capacity error; run it repeatedly:

   ```bash
   just -f infra/justfile apply-retry
   MAX_ATTEMPTS=240 SLEEP_SECONDS=120 just -f infra/justfile apply-retry   # ~8h
   ```

2. **Ask before you launch.** OCI's capacity report says whether capacity exists
   for a shape *without* creating anything — one cheap read-only call instead of
   a plan+apply, so it can tighten the retry cadence:

   ```bash
   oci compute compute-capacity-report create \
     --compartment-id "$TENANCY_OCID" \
     --availability-domain FYEl:US-SANJOSE-1-AD-1 \
     --shape-availabilities '[{"instanceShape":"VM.Standard.A1.Flex",
       "instanceShapeConfig":{"ocpus":2,"memoryInGBs":12},
       "faultDomain":"FAULT-DOMAIN-1"}]'
   ```

   Treat it as a signal, not a hard gate: in this region it has only ever
   answered `OUT_OF_HOST_CAPACITY`, and no non-ARM shape reported `AVAILABLE`
   either, so a green report is not guaranteed to arrive before the capacity
   does. Keep making real attempts.

3. **Upgrade the tenancy to Pay As You Go.** Multiple independent sources —
   including the maintainer of the best-known retry script — report that PAYG
   accounts are not subject to this lottery and keep the Always Free allowance;
   the mid-2026 cut to 2 OCPU / 12 GB was reported as applying to Always Free
   tenancies only (Oracle has not confirmed that publicly).
   It costs a payment method on the account, and dathomir stays free only while
   it stays inside the allowances, which is why this was deliberately not done.
   The same sources warn that Oracle reclaims *idle* Always Free resources, so an
   unused dathomir can be taken back even after you win the lottery.

Checked, and they do **not** help here:

- **Bumping the availability domain** — this region has exactly one
  (`FYEl:US-SANJOSE-1-AD-1`), so `availability_domain_number` has nothing to
  point at.
- **Asking for less** — the capacity report answers `OUT_OF_HOST_CAPACITY` for
  1 OCPU / 1 GB as well as 1/6 and 2/12, so a smaller request does not unlock
  this region.
- **Another region** — Always Free ARM is only usable in the tenancy's home
  region.
- The often-repeated *"launch a bigger shape, then shrink to the free limits"*
  trick is PAYG-only, and 2/12 is the ceiling for this tenancy anyway
  (`standard-a1-core-count = 2`, `standard-a1-memory-count = 12`).

## Accessing the VPS

`dathomir` has no public IP. Connect over Tailscale:

```bash
ssh root@dathomir      # NixOS
ssh ubuntu@dathomir    # only before the conversion
```

The Tailscale auth key in `secrets/oci.yaml` decides *which* tailnet the instance
joins: cloud-init uses whatever key it is handed, and an auth key belongs to one
account, so a key from a different tailnet silently registers the box there
instead — along with its DNS name. Keep that key and the tailnet you expect this
host to appear on in step, and note that a Tailscale account switch on your
workstation does not move the host.

Key handling differs either side of the conversion. The converted system takes
its root keys from `hosts/dathomir/default.nix` (three of them). The **pre-conversion**
Ubuntu stage authorizes only `ssh_public_key` from `infra/variables.tf`, and OCI
will not add keys to a running instance — `ssh_authorized_keys` cannot be changed
after launch — so widening that variable only takes effect on the next instance
replacement, which means re-running the conversion.

`infra/variables.tf` seeds the `ssh_authorized_keys` metadata (default: the
primary dathomir access key), which cloud-init applies to the `ubuntu` user;
`nixos-infect` then gives root the same keys. In NixOS, root login is
key-only (`PermitRootLogin = "prohibit-password"`), which is what
`just nixos-deploy` needs — a change from the previous design, which forbade
root login entirely because nothing deployed to the box.

If the tailnet name comes back as `dathomir-1`, note that deleting the stale node
does not rename the live one: the suffix was fixed when this node registered while
`dathomir` was taken. Rename the device in the Tailscale admin console (Devices →
this host) and MagicDNS follows — the host's own hostname is already `dathomir`, so
nothing on the box needs changing.

## Tailscale exit node (cloud egress)

dathomir offers itself as an exit node: selecting it routes a client's internet
traffic through OCI instead of the local network. It exists because the home
uplink is a single point of failure — coruscant as an exit node dies with the
home connection, while dathomir keeps working from anywhere. From endor the path
is direct (OCI's NAT gateway gives the box a public SNAT address that Tailscale
traverses; no `assign_public_ip`) at roughly 32 ms, in `us-sanjose-1`.

The configuration is three options in the host's module
(`hosts/dathomir/configuration.nix`):

```nix
useRoutingFeatures = "server";                # IPv4/IPv6 forwarding for NAT
extraSetFlags = [ "--advertise-exit-node" ];  # `tailscale set`, every start
```

`extraSetFlags`, not `extraUpFlags`: nixpkgs only runs `tailscale up` when the
node has no identity, and `/var/lib/tailscale` survives a switch, so an
`extraUpFlags` advertisement never reaches a live node. `modules/nixos/common.nix`
already uses `extraSetFlags`, so coruscant and threepio advertise as well — the
Pi hosts were simply never *approved*, which is why `tailscale exit-node list`
used to come back empty.

The setter is a oneshot (`tailscaled-set`) wired `WantedBy=tailscaled.service`,
so the first switch that adds the flag does **not** start it on an already
running daemon — run `sudo systemctl start tailscaled-set` once (a daemon
restart or reboot would too). It only has to happen once: the advertisement
lives in Tailscale's prefs afterwards.

Approval is separate from advertising. `infra/tailscale/tailscale.tf` has an
`autoApprovers.exitNode` entry for `tag:server-ha` and `tag:server-infra`, so the
console click is not needed; apply the policy with `just -f infra/justfile tf
apply` before expecting the node to show up. `tailscale exit-node list` is the
only reliable check, and it hides two cases: advertising without approval, and
approval without advertising. Auto-approval fires when a node advertises, so a
node that was already advertising before the policy changed needs its
advertisement toggled once (`tailscale set --advertise-exit-node=false`, then
`--advertise-exit-node`) instead of a console click — that is how coruscant
became selectable.

**Key expiry is disabled on both servers** (`tailscale status --json` reports
`KeyExpiry: null` for each): exit-node routes are fail-closed, so a client keeps
sending traffic to a node whose key lapsed and loses internet rather than
falling back.

Use it:

```bash
sudo tailscale set --exit-node=dathomir   # route all traffic through OCI
sudo tailscale set --exit-node=           # back to the local network
```

Caveats worth knowing before defaulting to it:

- **No IPv6.** dathomir has no global IPv6, so IPv6 destinations do not work
  while it is the exit node. Adding an IPv6 /64 to the OCI VNIC is the fix and is
  not done yet.
- **No failover.** Tailscale does not switch exit nodes automatically; if
  dathomir is down while selected, the client has no internet until it is
  deselected. Leave the default unset and switch by hand.
- **Egress is metered.** Everything a client pulls while exiting leaves OCI, so
  it counts against the Always Free 10 TB/month. Fine for remote work; not for
  seeding or all-day 4K.
- **It is a datacenter address.** Streaming services and some geo-gated sites
  treat OCI ranges differently from a home connection, and every byte is visible
  to the provider in the same way an ISP sees it.
- **Blast radius.** The `nixos` user is `wheel` with passwordless sudo on this
  host and members may SSH to it (see the policy notes in
  `infra/tailscale/NOTES.md`), so an exit node here makes that path worth
  attacking, not just a build host.

## Beszel hub (tailnet-only, with a real TLS name)

dathomir runs the beszel **hub**, as the Pi hosts do, published by Caddy at
`beszel-domain` from `secrets/dathomir.yaml` with a Cloudflare DNS-01
certificate. The name is a genuine one on the Cloudflare zone, but its A record
points at this host's **tailnet** address — so it resolves, and is unroutable
outside the tailnet. No public IP, no inbound firewall rule, no tunnel.

Caddy's build (upstream plus the Cloudflare DNS plugin) comes from
`nix-caddy.nix`, shared with the Pi hosts so the plugin version and its hash are
defined once.

Two steps are manual, and **the order matters**:

1. Install the host's age key at `/var/lib/sops-nix/key.txt` — it is in 1Password,
   and also on the workstation at `~/.config/sops/age/host-keys/dathomir.txt`.
   Do this *before* deploying: Caddy's config file comes from a sops template, so
   a switch without the key leaves Caddy broken.
2. Point the `beszel-domain` A record at dathomir's tailnet address
   (`tailscale ip -4 dathomir-1`). Tailscale keeps a node's address stable.

The hub itself stays on `127.0.0.1:8090`, so only Caddy is reachable. Clients must
be on the same tailnet as dathomir — including any host that should *report* to
the hub, since Tailscale-only cuts both ways.

dathomir also runs an **external liveness check** for coruscant
(`coruscant-reachability.timer`, every 10 minutes): it runs `tailscale ping`
(which bypasses the tailnet policy filter by design, so no grant is needed)
and completes a TCP handshake on port 443 against Caddy. The hub only knows
what the agent tells it, so a host whose agent is healthy while its services
are dead still reads `up` — this closes that gap, and it fails a *unit*,
which the beszel `SystemdFailed` alert turns into a phone notification. It
deliberately uses no SSH key (only a TCP connect), so rotating credentials
cannot silently break it. Checking 443 rather than 22 also proves Home
Assistant is alive, not just sshd. Limitation: a box whose filesystem has
stopped accepting writes can still complete a TCP handshake; that is what
the storage canary on the host itself is for.

The hub reads `APP_URL` from a sops-rendered env file (`beszel-hub-env`) so the
links it puts in notifications point at `https://<beszel-domain>` rather than the
built-in `http://localhost:8090` fallback, which is useless from a phone. If you
change the hub's public name, the alert links follow the secret automatically.

Everything else about the hub lives in its database, not in this repo: users,
notification channels, alert rules and thresholds, history, and the keypair agents
verify. `modules/nixos/beszel-hub-restic.nix` therefore backs
`/var/lib/private/beszel-hub` up nightly to the same R2 bucket under its own
`dathomir` repository — see [docs/backups.md](backups.md#the-beszel-hubs-state-dathomir).
Alerts still have to be created in the UI; a rebuilt hub restores them from the last
snapshot, not from a deploy.

dathomir also runs the **agent**, and coruscant runs one pointed at this hub over
the tailnet. Both authenticate with a **universal token** — create it once at
`/settings/tokens` and put the same value in each host's `beszel-token` secret —
and dial the hub over an outgoing WebSocket connection. So nothing has to reach the
agent, the hub needs no per-system key, and provisioning an agent is a shared
secret, the hub's SSH public key, plus a deploy rather than a click in the UI.
The agent also needs the hub's SSH public key (`beszel-key`, derived from the
hub's keypair with `ssh-keygen -y`) to verify the hub's auth-challenge signature —
beszel agents refuse to start without it even in token mode. The unit also
joins `systemd-journal` so the hub UI can show each service's journal, not just
its status — without that group the logs panel is hidden. A missing secret fails
activation, so add it before deploying.

## Gatus (endpoint monitoring, tailnet-only)

dathomir runs [Gatus](https://gatus.io) — declarative endpoint monitoring —
published by Caddy at `gatus-domain` (`status.figtreelab.dev`) from
`secrets/dathomir.yaml`, tailnet-only like the hub and Pocket ID. The A record
points at this host's tailnet address; Caddy terminates TLS via the same
Cloudflare DNS-01 setup.

Gatus stays on `127.0.0.1:8088`, checks Home Assistant and coruscant's 443 over
the tailnet plus the hub, Pocket ID, and both TLS certificates locally, and
needs the `gatus-domain` A record pointed at the tailnet address before the
first deploy (same step as `beszel-domain` above).

Unlike the hub, its config is fully declarative: monitors, alerting, and UI
settings live in `modules/nixos/gatus.nix` (`services.gatus.settings`), so a
rebuild never loses a check. Only derived history (uptime results, events) is
state — SQLite at `/var/lib/gatus/gatus.db` — and `modules/nixos/gatus-restic.nix`
backs that up nightly to the same R2 `dathomir` repository under its own `gatus`
tag. Notification tokens must interpolate via `${VAR}` from the sops-rendered
`gatus.env` file, never in `settings` literally (the rendered YAML is
world-readable in the store).

Alerts go to hosted [ntfy.sh](https://ntfy.sh), not a self-hosted notifier:
Gatus and its alert channel must not share a failure domain, or the alerts you
most need — the ones about dathomir itself dying — never fire. The topic name
is the password (unguessable, held as `ntfy-topic` in `secrets/dathomir.yaml`
and interpolated as `${NTFY_TOPIC}`); every endpoint alerts with
`failure-threshold: 3`, `send-on-resolved: true`. Subscribe the phone app to
the topic to receive them.

The one failure Gatus can never report is dathomir itself dying — the hub,
Gatus, and every probe live on this box. `dathomir-heartbeat.timer` (every
10 minutes) therefore pings a hosted Healthchecks.io check
(`modules/nixos/dathomir-heartbeat.nix`); the *absence* of pings past the
check's grace is what pages, via Healthchecks.io's own ntfy integration to a
separate topic — off-box by design, so it survives the outage it reports. The
ping URL is a capability secret (`healthchecks-ping-url` in
`secrets/dathomir.yaml`), never literal in the module. If Gatus is down but
the box is up, the timer pings `$URL/fail` so the check goes red immediately.

## OpenKnowledge wiki (tailnet-only)

`wiki.<domain>` (`wiki.figtreelab.dev`) serves
[OpenKnowledge](https://openknowledge.ai) — a local-first Markdown knowledge
base with a browser editor and an MCP endpoint at `/mcp` — from this host.
Same tailnet-only posture as the hub, Pocket ID and Gatus: the A record
(`cloudflare_dns_record.wiki` in `infra/dns.tf`) points at dathomir's tailscale
address, Caddy terminates TLS via the Cloudflare DNS-01 setup, and the server
itself listens only on `127.0.0.1:8080`.

The project it serves is a **clone of the private notes repo**
(`wiki-git-remote` in `secrets/dathomir.yaml`, today `adace123/PersonalWiki`),
kept at `/var/lib/open-knowledge/notes`. `modules/nixos/open-knowledge.nix`
clones it on first boot, runs `ok init`, and seeds `autoSync.mode = full` into
`.ok/local/config.yml` so browser edits are committed and pushed back on a
schedule (pull 30 s, push 60 s by default). Pushing uses a repo-scoped
**write deploy key** (`wiki-deploy-key`), not a user token: ssh config for it
is written into the service's `$HOME` (`/var/lib/open-knowledge/home`), so
`known_hosts` and git config never land inside the notes repo.

Two things about the package are worth knowing, because both silently break it:

- It comes from the `open-knowledge` flake input — a fork
  (`adace123/open-knowledge`) whose `nix/package.nix` wraps the published npm
  release rather than building the monorepo. Its own workflow bumps the npm pin
  weekly; this repo's Dependabot bumps the input.
- `nix/package.nix` patches the bundle's internal git spawns. The CLI calls
  `.env({GIT_DIR: …})`, which **replaces** the child environment: without
  `PATH` the spawn fails with `ENOENT` on NixOS, and without `HOME` git cannot
  read its config. Either way edit history is disabled with no error.

`ok init` also writes project-local copies of its own skill docs into
`.agents/`, `.claude/`, `.codex/`, `.cursor/`, `.opencode/` and `.pi/`
(`--no-skills` only covers user-global bundles). They are markdown, so the
start script deletes them and adds them to `.okignore` and
`.git/info/exclude` — otherwise they would be indexed as wiki pages and
committed to the notes repo.

State is `/var/lib/open-knowledge`: the clone plus `.ok/` (publish metadata,
sync bookkeeping, and the edit-history repo at `.git/ok`), all of which
`modules/nixos/open-knowledge-restic.nix` backs up nightly to the R2 `dathomir`
repository under its own `open-knowledge` tag. Restore it by stopping
`open-knowledge.service`, restoring `/var/lib/open-knowledge`, and starting it
again.

There is **no auth proxy** in front of the wiki: the tailnet is the access
layer, exactly as for the hub. Every tailnet member can therefore read and
write the notes. If that ever needs to change, the fix belongs at the edge
(Cloudflare Access, `oauth2-proxy`) — the server has no authentication of its
own, and `OK_ALLOW_EXTERNAL=1` is what makes it accept proxied requests at all.

## Audiobookshelf (audiobooks and podcasts, tailnet-only)

`audiobookshelf.<domain>` serves [Audiobookshelf](https://www.audiobookshelf.org)
— a self-hosted audiobook and podcast server with its own Android and iOS apps,
progress sync, offline downloads and background playback — from this host.
Same tailnet-only posture as the hub, Pocket ID, Gatus and the wiki: the A
record (`cloudflare_dns_record.audiobookshelf` in `infra/dns.tf`) points at
dathomir's tailnet address, Caddy terminates TLS via the same Cloudflare
DNS-01 setup, and the server itself listens only on `127.0.0.1:8000`
(`services.audiobookshelf` in `modules/nixos/audiobookshelf.nix`, NixOS
default port 8000).

The point of it here is the private podcast series: the episodes are made
elsewhere and uploaded to Audiobookshelf, which becomes the listening library.
It is **not** a public podcast host. Because the address is only routable on
the tailnet, a server-side fetcher such as Pocket Casts cannot reach it at all,
and its RSS feed (opened per library item in Audiobookshelf) is only usable
from a client already on the tailnet — the Audiobookshelf app itself, or
AntennaPod on a phone with Tailscale running. If a public feed is ever wanted,
that is a different design (public IP or tunnel), not a flag on this one.

Two steps are manual, and the order matters:

1. Add the domain in **both** secrets files, with the same value
   (for example `audiobookshelf.figtreelab.dev`): `audiobookshelf-domain` in
   `secrets/dathomir.yaml` (what Caddy reads) and `audiobookshelf-domain` in
   `secrets/oci.yaml` (what `infra/tofu-env.sh` turns into
   `TF_VAR_audiobookshelf_domain` for the DNS record). A missing sops secret
   fails activation, so do this before deploying. On the DNS side a missing
   key is caught earlier: `infra/tofu-env.sh` refuses to run when the key is
   absent or `null`, because `yq` would otherwise hand OpenTofu the literal
   string `null` and apply a record named after it.
2. Apply the DNS record (`just -f infra/justfile tf apply`), then deploy
   (`NHOST=dathomir just nixos-deploy dathomir`).

First run, in the web UI at `https://<audiobookshelf-domain>`:

1. Create the root admin account (first account becomes admin).
2. Add a **Podcast** library pointing at `/var/lib/audiobookshelf/podcasts`
   (created by the module, owned by the `audiobookshelf` user). Podcast
   libraries are flat: one folder per show, episodes directly inside it, e.g.
   `<show>/Episode 1.mp3` under that path — no season folders.
3. Upload episodes either in the UI (**Upload Media**), via the API
   (`POST /api/upload`, with an API key from Settings), or by copying the
   MP3s into the library folder over SSH and scanning the library. The two
   media directories are `0750 audiobookshelf:audiobookshelf`, so an SSH copy
   has to run as root and end with
   `chown -R audiobookshelf:audiobookshelf` on what was copied — otherwise the
   scanner cannot read the files.
   Juno uploads this way once the server is up: it needs the server URL and
   an API key (or SSH access to the library folder), not a new Nix change.

### Per-episode cover artwork (local fork)

Upstream has no per-episode artwork — one image per show, tracked in
[advplyr/audiobookshelf#1573](https://github.com/advplyr/audiobookshelf/issues/1573)
— so `modules/nixos/audiobookshelf.nix` builds
[adace123/audiobookshelf](https://github.com/adace123/audiobookshelf) branch
`fork-2.37.2-episode-covers` instead of the official package. That branch is
upstream `v2.37.2` plus
[#5699](https://github.com/advplyr/audiobookshelf/pull/5699) (server:
`podcastEpisodes.coverPath`/`imageURL`, embedded-art extraction in the podcast
scanner, `GET /api/podcasts/:id/episode/:episodeId/cover` which 302s to the show
cover when an episode has none) plus the web-client half that PR leaves out:
the episode view, the episode rows and the player show the episode's own image.

Two things to know before touching it:

- **The version bump is load-bearing.** The fork reports `2.38.0` because
  `MigrationManager` skips migrations when the server version equals the recorded
  database version; at `2.37.2` the bundled `v2.38.0-add-episode-cover` migration
  would never run and the podcast tables would lack the new columns. The cost is
  that the database is then at `2.38.0`, ahead of upstream — when upstream ships
  its own `2.38.0`, compare its migrations with
  `v2.38.0-add-episode-cover.js` before switching back to the official package
  (switching back while `2.38.0` is "newer" runs the down migration and drops
  the columns, which is safe but means the fork must be re-deployed to get the
  artwork again). First start backs the database up to
  `config/absdatabase.backup.sqlite` automatically.
- **Updating the fork** is two steps:

  1. Merge the upstream tag into the branch and push it:
     `git checkout fork-2.37.2-episode-covers && git merge --no-ff v<newtag>`
     (or cherry-pick fixes). Both `npmDepsHash` pins stay valid as long as the
     fork touches neither `package-lock.json` — check that in the merge diff.
  2. `just update-input audiobookshelf-fork`, then build/switch. `flake.lock`
     pins the resolved rev and narHash; dependabot's weekly
     `flake-input-updates` run also picks up branch movement, so branch pushes
     are build-validated by CI before they reach a manual update.

  **The migration rule that goes with each update:** the recorded database
  version is whatever the fork last reported (`2.38.0` today), and
  `MigrationManager` only runs migrations strictly newer than that. So when an
  upstream release ships migrations numbered `<= 2.38.0`, they would be
  skipped on this database — check the release's
  `server/migrations/` against the recorded version and rename (or port) those
  files above it, then confirm the boot log lists them under
  `[MigrationManager] Migrations to run`. Our own
  `v2.38.0-add-episode-cover.js` gets dropped from the branch once upstream
  absorbs the episode-cover code.

Art comes from the file: an episode shows its own image when the uploaded MP3
carries embedded art (`APIC`), and the show cover otherwise. The official
Android and iOS apps are separate projects and still show one image per show.

State is `/var/lib/audiobookshelf`: the SQLite database (users, libraries,
progress) in `config/`, metadata, and the MP3s under `podcasts/` and
`audiobooks/`. `modules/nixos/audiobookshelf-restic.nix` backs it up nightly
to the R2 `dathomir` repository under its own `audiobookshelf` tag, as two
snapshots: `config/` and `metadata/` while the service is stopped (seconds,
like the other jobs), then the media directories with it running, because a
media upload to R2 can take minutes and the app must not be offline for it.
Restoring therefore means restoring both snapshots: stop
`audiobookshelf.service`, restore into `/var/lib/audiobookshelf`, start it
again. The backup grows with the library, since it includes the MP3s — if the
library ever gets large, revisit whether media belongs in the backup or only
the database does.

## Pocket ID (passkey login for the hub)

`id.<domain>` serves [Pocket ID](https://pocket-id.org) from dathomir — a
passkey-based identity provider the hub delegates its logins to, so signing in uses
a passkey rather than a password. It is published exactly like the hub: a public
name whose A record points at this host's tailnet address.

Two things are worth knowing before touching its configuration:

- **`APP_URL` and `ENCRYPTION_KEY` are supplied through
  `services.pocket-id.credentials`, not `settings`.** A settings value is rendered
  into the Nix store at build time, where a sops placeholder cannot be substituted
  (it lands literally, and Pocket ID rejects it) — and the module appends its own
  settings file *after* the host's, so its `APP_URL = http://localhost` default would
  win regardless. Credentials are exported inside the start script, after
  `EnvironmentFile` is applied. Pocket ID also wants a *full URL*: a credential is
  read verbatim, so the `https://` scheme has to be in the file a template renders —
  pointing the credential at the bare domain secret gives "APP_URL must not contain a
  path", because a scheme-less string parses as one.
- **The OIDC client for the hub lives in the hub's own settings, not this repo**
  (client id, secret and the three endpoints). It is the one piece of this setup that
  is not declarative.

Enrolment: open `https://id.<domain>`, create the admin account with a passkey, then
**Administration → OIDC Clients → Add** with callback
`https://monitoring.<domain>/api/oauth2-redirect`, PKCE on, and verified emails on
(the hub requires a verified address). On the client's **Access** tab,
choose **All Users** (or tick a group): a UI-created client defaults to
**Selected user groups** with nothing ticked, which rejects every sign-in
with "You are not allowed to access this service". Paste those values into
the hub's OAuth2 settings.

The hub runs with `USER_CREATION=true`. **`DISABLE_PASSWORD_AUTH=true` is deliberately
not set** — switch it on only once a passkey login has been verified, because doing
it first locks everyone out of the hub.

Neither Pocket ID's database nor the hub's is backed up, so losing this host means
re-enrolling passkeys and re-adding systems; see [docs/backups.md](backups.md).

## T3 Code (remote environment)

`modules/nixos/t3code.nix` runs a T3 Code server here so the desktop app on
endor can link this host as a **remote environment**: threads started against it
run their agents on dathomir, and the work stays here.

- **`t3code`** from llm-agents, pinned by the flake, with `providerPackages`
  trimmed to `claude-code` and `codex` — the default set would put five agent
  CLIs on a 45 GB Always-Free disk for the two the threads here use.
- **`systemd.services.t3code`** — a *system* unit running as `nixos`, not
  upstream's `t3 service install` user unit. That one is rewritten by
  `t3 update`, which would fight the flake for the version, and it needs
  lingering to survive logout. Nothing here needs a user manager kept alive.
- **Binding** — `T3CODE_LAN=true` listens on the LAN and tailnet addresses
  rather than loopback. There is no public IP and no vhost: the tailnet is the
  only way in. Binding is not the access control — a new client still needs a
  pairing code from `t3 pair` on the host, and those are never logged.
- **Reachability** — served two ways, both tailnet-only:
  - **`https://t3.figtreelab.dev`** through Caddy on `:443`, which is what the
    phone and the hosted web app use. The name is a `t3-domain` sops secret, the
    DNS record lives in `infra/dns.tf`, and every member device already reaches
    `dathomir:443` — so this route needs no per-device ACL grant.
  - **`tcp:3773` direct**, granted in `infra/tailscale/tailscale.tf` to **endor
    only** (`{"src": ["endor"], "dst": ["dathomir"], "ip": ["tcp:3773"]}`).
  T3 is a direct HTTP client rather than one of Caddy's `:443` vhosts, so the
  desktop app uses the port; `t3 pair` prints a LAN address, so the pairing link
  the Mac uses carries the tailnet IP instead
  (`http://100.89.136.120:3773/pair#token=…`).
- **Providers** — the wrapper puts `claude`, `codex` and `pi` on the server's
  `PATH`; `git` and `gh` come from the unit's `path` because an agent needs them
  to commit, push and open the pull request a thread is about. Each provider is
  still authenticated here, as `nixos`, with its own CLI: those logins are what
  the server inherits, and `~/.pi` (extensions, MCP, providers) is per-host, so
  pi starts bare here and needs one sign-in:

  ```bash
  ssh -t nixos@dathomir-1 pi        # sign in as nixos; nothing is shared with endor
  ```

  pi is llm-agents' build (1.10.0), not this repo's `inputs.pi` pin (1.4.0, what
  endor runs): the pin has no aarch64-linux build in any configured
  substituter, so it would compile on this 2 vCPU host, while llm-agents'
  substitutes from `cache.numtide.com`. Same upstream project, and the two are
  independent agents, so the versions do not have to agree.

  `nodejs` is on the system PATH for pi's own package manager only: `pi install`
  and `pi update` shell out to `npm` to fetch extensions, and the host has no
  node otherwise. Running pi does not need it.

  Extensions are that user's own state, installed once as `nixos` — not
  declarative, because they are npm packages fetched at install time:

  ```bash
  pi install npm:@commandcode/pi-commandcode-provider@0.3.0   # Command Code sub
  ```

  Their credentials land in `~/.pi/agent/auth.json`, mode `0600`. For Command
  Code the entry is a static `{type: "api_key", key}` — no refresh token, so a
  copy cannot fight the original over rotation and a thread's provider needs only
  that file to exist. This host's copy came from endor; to replace it, either run
  `pi` here and `/login command-code`, or copy the entry again. Verify with:

  ```bash
  pi list                                                    # the package
  pi -p ok --model command-code/deepseek/deepseek-v4.1-flash  # the credential
  ```

  Only what was installed here is present: no extensions, no MCP servers, and no
  other provider credentials from endor, so a thread on this host cannot use
  `opencode-go` or `openrouter` until those are added the same way.
- **GitHub** — `git` and `gh` are on the system PATH *and* the unit's, with an
  identity in `/etc/gitconfig` matching endor's (`modules/home/git.nix`), minus
  the signing key: 1Password's SSH agent is not on this host, and a signingkey
  without a reachable agent fails every commit. Without that identity git refuses
  to commit at all, which is what an agent hits first.

  `gh` needs a token and there is no browser here for `gh auth login`, so it
  comes from sops: `gh-token` in `secrets/dathomir.yaml` is rendered into
  `/run/secrets/rendered/t3code-env` (`0400`, owner `nixos`) and the unit loads it
  as `EnvironmentFile`, giving both `gh` and the credential helper `GH_TOKEN`.
  An SSH session gets the same by hand:

  ```bash
  set -a; . /run/secrets/rendered/t3code-env; set +a
  git -C ~/nixos-config-v2 push          # gh serves the credential
  gh auth status                          # shows the token's scopes
  ```

  Rotating it is a sops edit plus `systemctl restart t3code` — the rendered file
  keeps its path, so systemd only restarts on a *template* change, not a value
  change. A fine-grained PAT scoped to the repos agents should touch (Contents,
  Pull requests, Issues) is the right shape; nothing here needs `repo` on every
  repository the account can see.
- **Headroom** — the server itself is small; the agents are what fill a 2 vCPU /
  12 GB box. `OOMPolicy = continue` keeps the server up when one agent is killed
  for memory instead of taking every thread down with it, and the app itself
  reports "Low on memory" / "Machine overloaded" in the sidebar.
- **Worktree cleanup** — `worktreeOnMerge` and `worktreeOnDelete` are settings of
  *this environment*, not of the app. `t3code.nix` merges them into
  `~/.t3/userdata/settings.json` at every activation instead of owning that file,
  because the server writes provider instances, favourites and project overrides
  there too. Turning them off in the GUI reverts on the next switch, by design.
- **Backup** — `t3code-restic.nix` sends `~/.t3/userdata` to the same R2 repository
  as the other dathomir jobs (tag `t3code`, 03:30). It does **not** stop the
  service — a thread can be mid-turn for hours — so the database is snapshotted
  with SQLite's own `.backup` and the rest is copied as files. Worktrees, caches
  and the provider CLIs' state are excluded. See
  [docs/backups.md](backups.md#the-items).
- **Phone** — install the T3 Code mobile app (iOS/Android), which is a *remote*:
the work stays here. Pair it through the Caddy name, since the Caddy name is what
the phone can resolve and the existing `tcp:443` grant already covers it. Paired
devices stay signed in while active; a client idle for 30 days must re-pair.

Linking it from the Mac:

```bash
ssh nixos@dathomir-1 't3 pair'      # pairing code for the desktop app
# then, from the app: Settings -> Sharing & access, or `t3 environment link`
t3 environment list                  # shows whether each link answers
```

`t3 pair --tailscale` is not the shortcut it looks like: it runs `tailscale
serve`, which needs root or `tailscale set --operator=nixos` on the host, and it
would want `:443` — already Caddy's.

## Destroying the VPS

Destroying the instance is reversible (state is in R2), but remember it also
prunes nothing else — the R2 bucket also holds Restic backups (see
[docs/backups.md](backups.md)). Don't delete the bucket without checking both.

```bash
just -f infra/justfile destroy
```

**This is deliberately blocked by a `prevent_destroy` lifecycle guard** in
`infra/main.tf`: the instance's OS is not reproducible from the platform image —
it was converted in place — so destroying it throws the conversion away. Delete
the `lifecycle` block first when a replacement is genuinely what you want, then
re-run `just dathomir-convert` afterwards.

The same block pins two create-time attributes, so ordinary plans stay clean
instead of proposing that replacement:

- `metadata["ssh_authorized_keys"]` — the live metadata still carries the
  throwaway break-glass key used during the first provisioning, and OCI refuses
  to change `ssh_authorized_keys` on a running instance, so it can only ever be
  set at creation. Post-conversion access comes from `hosts/dathomir/default.nix`.
- `source_details` — Oracle publishes new builds of the same platform release,
  and the `oci_core_images` data source sorts by creation time, so its newest id
  stops describing the image this instance booted.

A deliberate replacement (lifecycle block removed) reseeds both from the current
config and data source.

## Related docs

- [docs/deployment.md](deployment.md) — deploy/rollback/generations commands.
- [docs/backups.md](backups.md) — the shared R2 bucket and disaster recovery.
- [docs/secrets.md](secrets.md) — `secrets/oci.yaml` and OCI credentials.
