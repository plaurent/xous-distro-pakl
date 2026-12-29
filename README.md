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

### 1. Clone xous-core

```sh
git clone https://github.com/betrusted-io/xous-core.git
git -C xous-core checkout dev          # or a tag this distro targets
```

### 2. Clone the apps you want (optional)

`sync.sh` clones every enabled app for you, so this step is not required. It is
worth doing anyway if you intend to **work on** an app: sync leaves an existing
clone alone (see the caveat below), so a clone you make here is the one it uses.

Apps go in `<xous-core>/apps/<name>/`, because every app resolves its xous-core
dependencies by relative path (`path = "../../services/gam"`). That location is
not optional.

```sh
# The two most commonly hacked on. Directory names must match image.toml.
git clone https://github.com/plaurent/xous-app-edlin   xous-core/apps/edlin
git clone https://github.com/plaurent/xous-app-email   xous-core/apps/email
```

Any of the others work the same way:

```sh
git clone https://github.com/plaurent/xous-app-amber          xous-core/apps/amber
git clone https://github.com/plaurent/xous-app-sidplayer      xous-core/apps/sidplayer
git clone https://github.com/plaurent/xous-app-ollama-client  xous-core/apps/ollama-client
git clone https://github.com/plaurent/xous-app-irc-client     xous-core/apps/irc-client
git clone https://github.com/plaurent/xous-app-localwiki      xous-core/apps/localwiki
git clone https://github.com/plaurent/xous-app-worldclock     xous-core/apps/worldclock
git clone https://github.com/plaurent/xous-app-paklis         xous-core/apps/paklis
git clone https://github.com/plaurent/xous-app-paklman        xous-core/apps/paklman
```

If you clone nothing, step 3 still produces a working image.

### 3. Sync and build

```sh
./sync.sh ~/Code/xous-core             # patch xous-core, vendor apps, place fragments

APPS=$(./sync.sh --apps-only | tr '\n' ' ')   # e.g. "edlin email sidplayer ..."
cd ~/Code/xous-core && cargo xtask app-image $APPS
```

**The app list in the command matters.** `app-image` takes apps as *positional
arguments*, and omitting them produces an image with **no apps in it** -- not
"all apps". `--apps-only` prints exactly the enabled apps from `image.toml`, one
per line, so the build always matches what you vendored:

```sh
$ ./sync.sh --apps-only
edlin
email
sidplayer
...
```

`sync.sh` prints the finished command for you at the end of a successful run, so
copying it from there is the simplest path:

```
sync:   cd ~/Code/xous-core && cargo xtask app-image edlin email sidplayer ...
```

Add `-xip` to the subcommand for the XIP variant: `cargo xtask app-image-xip ...`.

`sync.sh` is idempotent: it applies any outstanding xous-core patches, clones
anything missing, places the manifest fragments, and copies app sources into
place. Re-running is a no-op.

Preview without touching anything with `./sync.sh <dir> --dry-run`, and prune
apps that are no longer in `image.toml` with `--clean`.

### Building an image with only some of the apps

To restrict an image, **edit `image.toml`** -- clone fewer repos and sync will
simply clone the rest for you. Either delete the `[[app]]` block, or set
`enabled = false` to keep the entry as documentation:

```toml
[[app]]
name = "sigchat"
repo = "https://github.com/betrusted-io/sigchat"
rev = "main"
enabled = false
```

Then `./sync.sh <dir> --clean` removes the now-unwanted checkouts and fragments,
and `--apps-only` reflects the reduced set. The shipped `image.toml` has sigchat
disabled, so a default build already excludes it.

Note that `sync.sh` still *clones* every enabled app even if you have already
hand-cloned a subset -- that is intentional, so a partially set-up tree converges
to a complete one. It is only the build's app list, via `--apps-only`, that
narrows the image.

### Caveat: `sync.sh` moves an existing clone to the pinned revision

A pre-existing `apps/<name>/.git` is **never re-cloned or deleted**, so local
commits are preserved. It *is* checked out to the revision in `image.toml`:

- If that revision is a **branch** (e.g. `rev = "main"`) and your clone is on
  that branch, nothing happens.
- If it is a **pinned SHA**, the clone is checked out **detached** at that
  commit. Your local work stays reachable via `git log --all` and
  `git reflog`, but `HEAD` moves.

So when developing an app, either keep local work on a branch and point `rev`
at that branch, or expect to re-attach afterwards with
`git switch -c my-work <sha>`.

## Patches to xous-core

Some apps need changes inside xous-core libraries. These are carried as
`git`-format patches in `patches/`, applied to an otherwise unmodified upstream
checkout — **not** as a fork.

The distro therefore works against **stock `upstream/dev`** today. The patches
are numbered in dependency order (`0000` first) and each one disappears the day
its change lands upstream.

| Patch | Needed by |
| --- | --- |
| `0000-app-manifest-fragments.patch` | **every out-of-tree app** (without it, nothing appears in the menu) |
| `0001-tls-probe-port.patch` | `ollama-client`, `irc-client`, `email` |
| `0002-libs-mail.patch` | `email`, `edlin` |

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
- **Apps use `path = "../../services/..."` dependencies**, so they must live at
  `<xous-core>/apps/<name>/`. `sync.sh` handles that placement.
- **Apps must be Cargo workspace members.** Cloning into `apps/` is not enough:
  Cargo only builds crates listed in the root `Cargo.toml`'s `members` array.
  `sync.sh` adds a `"apps/<name>", # added by xous-distro-pakl` line for each
  app and removes it again on `--clean`. Entries *without* that marker are
  treated as hand-written and left alone. The edit is textual, not a TOML
  round-trip, so the diff stays to one line per app.
- **Keep paths short.** Xous's log service dies if a source path exceeds ~128
  bytes, and `~/.cargo` paths count. Clone into a short directory.
