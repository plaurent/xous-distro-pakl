# xous-core patches

Small, ordered patches that `sync.sh` applies to a xous-core checkout before
building. They exist because some apps need changes inside xous-core libraries
that have no upstream equivalent yet.

This is deliberately **not** a fork. A patch:

- keeps an otherwise-unmodified upstream checkout usable (point
  `[distro] xous-core-rev` at a real upstream commit),
- makes the delta reviewable in isolation (a patch is a PR draft),
- fails loudly instead of drifting silently, and
- disappears once the change lands upstream — just delete the file.

## Current patches

| Patch | Touches | Needed by |
| --- | --- | --- |
| `0000-app-manifest-fragments.patch` | `xtask/src/app_manifest.rs` (+ `app_manifest_fragments.md`) | **every out-of-tree app** |
| `0001-tls-probe-port.patch` | `libs/tls/src/lib.rs` | `email`, `ollama-client`, `irc-client` |
| `0002-libs-mail.patch` | adds `libs/mail/`, registers it in `Cargo.toml` | `email`, `edlin` |
| `0003-lto-thin.patch` | `Cargo.toml` `[profile.release]` | **all apps** (build profile) |
| `0004-gam-large-system-style.patch` | `services/gam/src/lib.rs` | **all apps** (global UI style) |

All five apply cleanly in sequence to `upstream/dev` and are `git am`-formatted.

### 0000 -- app manifest fragments

Without this, **no out-of-tree app can appear in the app menu at all**.
`generate_app_menus` reads exactly one file, `apps/manifest.json`; anything a
distro drops into `apps/fragments/` is silently ignored, and the app builds but
never shows up in the launcher.

The patch makes it merge `apps/<app>/manifest.json` for each app in the build and
`apps/fragments/*.json`, with conflict detection and deterministic output. This is
the one patch the distro genuinely cannot do without; the others are per-app.

**Upstream status: not merged** (see `feat/app-manifest-merge`). If it lands,
delete this file -- nothing else in the distro depends on the branch.

### 0001 — `Tls::probe_port`

`Tls::probe()` hardcodes port 443, so no TLS service on another port can have
its certificate chain fetched; the trust-on-first-use modal never runs and the
connection fails closed.

| App | Port | Needs the patch? |
| --- | --- | --- |
| `irc-client` | 6697 | **Yes** — calls `probe_port(host, port)` |
| `ollama-client` | configurable (11434) | **Yes** — calls `probe_port(host, config.port)` |
| `email` | 993 / 465 | **Yes** — `src/email_app.rs` calls `probe_port(host, port)` for IMAPS/SMTPS before connecting |
| `sidplayer` | 443 | No — `tls.accessible()` → `probe()` → 443 is correct for it |
| `localwiki` | 443 | No — same |

The change adds `probe_port(host, port)` with the existing body and reduces
`probe` to `probe_port(host, 443)`. Purely additive.

**Upstream status: not merged.** Good first PR: small, additive, unblocks any
app talking to a non-HTTPS TLS service.

### 0002 — `libs/mail`

A new library (`libs/mail`, 601 lines) providing synchronous SMTP and IMAP
clients over `libs/tls`. Used by the `email` app and, since `cd06786fb`, by
`edlin` too.

- No async runtime, no tokio — drives the protocols directly over TLS streams,
  which suits Xous's cooperative scheduler.
- `rustls` pinned to `=0.22.2` to match `libs/tls`, so types crossing the
  boundary are the same crate instance.

**Upstream status: not merged.** This is *new functionality* rather than a fix,
so it is a harder sell upstream than 0001. Until it lands (or if it is rejected),
it belongs in this distro.

### 0003 -- thin LTO

Switches `[profile.release]` from upstream's `lto = "fat"` to `lto = "thin"`.

**Why.** Link Time Optimization lumps the whole program together so the linker
can see what is used and drop what is not -- very useful for saving storage on a
small device, but sometimes it gets too aggressive, and `fat` is the more
aggressive of the two modes.

Concretely: on hardware, a `fat`-LTO build has some retrobasic trig functions
(such as `SIN`/`COS`/`TAN`) returning wrong values, and other functions
crashing. Changing only this setting to `thin` makes them behave correctly, so
the difference is in the optimisation rather than the application code. The
precise mechanism inside fat LTO has not been isolated.

`thin` keeps cross-crate optimisation while being less aggressive about
discarding code, and the same programs then behave correctly. It also links
substantially faster, which matters across ten apps.

Fat LTO still builds and links everything, so this is **not** a compile fix --
the difference only appears at runtime, on hardware. That is also why it cannot
be caught by a local build or by CI: both produce a valid image either way.

This is the one patch that affects every app in the image, so it is worth knowing
it is applied even though no single app "needs" it.

**Upstream status: will probably not be merged** -- it is a project-wide build
policy choice, not a bug fix. Expect to carry it.

### 0004 -- Large system glyph style

Raises `gam::SYSTEM_STYLE` from `GlyphStyle::Tall` (19px) to `GlyphStyle::Large`
(24px). `SYSTEM_STYLE` is the single global style used across the shell: menus,
modal dialogs, the status bar, chat bubbles and, through
`modals::DEFAULT_STYLE`, the IME text-entry field -- so this enlarges all of them
together, which is the point.

`ExtraLarge` (30px) is available and was considered, but it is 1.6x `Tall`
rather than 1.26x, and the fixed-size constants in `gam/src/layouts/` are tuned
around the smaller heights. `Large` is the larger option that does not risk
clipping.

Like 0003, this affects every app in the image because the style is global.

**Upstream status: personal preference**, not a bug fix. Expect to carry it.

## One change deliberately NOT carried

`paklapps` also patches `services/gam/src/lib.rs`:

```rust
-pub const SYSTEM_STYLE: GlyphStyle = GlyphStyle::Tall;
+pub const SYSTEM_STYLE: GlyphStyle = GlyphStyle::Large;
```

That is a personal font-size preference, not a functional requirement, and it
would change the appearance of every app in a shared image. It is intentionally
excluded. If you want it, add it as a third patch — but it should not be part of
the default app set's contract.

## How `sync.sh` applies them

- Applied in filename order from `patches/*.patch`.
Patches are named so they apply in dependency order: `0000` adds the manifest
machinery, `0001`/`0002` add the TLS and mail libraries.

- **Idempotent**: if `git apply --reverse --check` succeeds, the patch is already
  present and is skipped.
- **Fails loudly**: if a patch neither applies nor is already applied, sync stops
  naming the patch. That means the upstream code moved underneath it.

## Rebasing after an upstream change

```sh
cd /path/to/xous-core              # at the new target revision
git checkout -b tmp-patch-base
git am ../xous-distro-pakl/patches/0001-tls-probe-port.patch
# ... resolve conflicts ...
git format-patch -1 -o ../xous-distro-pakl/patches/
```

Then re-run `./sync.sh` to confirm it applies again.

## Why not a fork or a git dependency?

- **A fork** (as sigchat does with `tunnell/xous-core@sigchat-v1.0`) means the
  distro can never track upstream, and every app inherits the fork's staleness.
  Two apps needing two different forks cannot coexist in one build.
- **A git dependency** cannot work: Cargo honours `[patch.crates-io]` only at the
  workspace root, so an out-of-tree app can never patch xous-core for itself.
