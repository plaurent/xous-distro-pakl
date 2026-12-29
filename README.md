# xous-distro-pakl

A *recipe* for building a Xous image containing a chosen set of out-of-tree apps.

This repo holds **no code**. It contains an `image.toml` (the app set, pinned to
revisions), the manifest fragments those apps contribute, and a small sync script
that vendors everything into a xous-core checkout so that
`cargo xtask app-image` can build it.

That split is deliberate:

| Concern | Lives in |
| --- | --- |
| Manifest merging, menu generation, image build | **xous-core** (`xtask`) |
| Each app's manifest fragment + source | **that app's own repo** |
| *Which* apps, at *which revisions* | **here** |

The tooling belongs upstream because menu generation (`generate_app_menus`) runs
in-process during the build and reads the tree it is building. The app set
belongs here because it changes for reasons the tool should not care about.

## Layout

```
image.toml        # the app set: name, source, revision
fragments/        # per-app manifest.json fragments (copied in by sync.sh)
patches/          # small xous-core library patches, applied by sync.sh
sync.sh           # vendor apps into a xous-core checkout
```

## Using it

```sh
git clone https://github.com/betrusted-io/xous-core.git
git -C xous-core checkout dev          # or a tag this distro targets

./sync.sh ~/Code/xous-core             # check out each app under apps/<name>/
cd ~/Code/xous-core
cargo xtask app-image precursor        # or: cargo xtask app-image
```

`sync.sh` is idempotent: it applies any outstanding xous-core patches, clones
anything missing, checks out the pinned revision, and copies the fragment into
place. Re-running is a no-op.

## Patches to xous-core

Some apps need changes inside xous-core libraries. These are carried as
`git`-format patches in `patches/`, applied to an otherwise unmodified upstream
checkout — **not** as a fork.

| Patch | Needed by |
| --- | --- |
| `0001-tls-probe-port.patch` | `ollama-client`, `irc-client`, `email` |

**0001** — `Tls::probe()` hardcodes port 443, so an app talking to a TLS service
on any other port (IRC on 6697, Ollama on 11434, IMAPS 993 / SMTPS 465) can never
run the trust-on-first-use flow and fails closed. The patch adds
`Tls::probe_port(host, port)` and makes `probe` a wrapper for `(host, 443)`, so
nothing existing changes behaviour.

**0002** — adds `libs/mail`, a synchronous SMTP/IMAP client with no async
runtime, and registers it as a workspace member. This is new functionality
rather than a fix, so it is a harder sell upstream than 0001.

One `paklapps` change is deliberately **not** carried: a personal
`SYSTEM_STYLE` font-size tweak in `services/gam/src/lib.rs`, which would alter
every app's appearance in a shared image.

`sync.sh` applies each patch only if it is not already present, and stops with an
error naming the patch if the upstream code moved underneath it. See
[`patches/README.md`](patches/README.md) for how to rebase a patch and why a fork
was rejected.

## How an app participates

An app repo needs exactly one thing to be usable here — a `manifest.json` at its
root, with the same shape as xous-core's `apps/manifest.json`:

```json
{
  "edlin": {
    "context_name": "edlin",
    "menu_name": {
      "appmenu.edlin": {
        "en": "Edlin editor",
        "en-tts": "Edlin editor",
        "fr": "Éditeur Edlin",
        "ja": "Edlin エディタ",
        "zh": "Edlin 编辑器"
      }
    }
  }
}
```

All five languages are required; `generate_app_menus` emits every locale into
`apps/i18n.json`.

If the app needs the `gam` menu sub-heading, add `"submenu": N`.

## Adding an app

1. Add a `[[app]]` block to `image.toml` with `name`, `repo`, and `rev`.
2. Copy the app's `manifest.json` into `fragments/<name>.json`
   (or let `sync.sh` do it — see below).
3. Run `./sync.sh <xous-core>` and build.

## Notes and limits

- **One xous-core revision per image.** Cargo allows one version of each crate
  per build graph, so every app here must be compatible with the `xous-core`
  revision in `[distro]`. Bump that first, then the apps.
- **Fragments must not collide.** Two apps claiming the same app key is a hard
  error in `generate_app_menus` (it panics with both file paths named). That is
  intentional — a silently wrong menu entry is very hard to debug on device.
- **Edlin/amber/sigchat currently use `path = "../../../xous-core"`.** `sync.sh`
  checks them out as siblings under `apps/`, so those relative paths resolve.
  Apps that use git dependencies instead need no special handling.
- **Keep paths short.** Xous's log service dies if a source path exceeds ~128
  bytes, and `~/.cargo` paths count. Clone into a short directory.
