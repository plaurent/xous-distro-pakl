# xous-distro-pakl

A *recipe* for building a Xous image containing a chosen set of out-of-tree apps.

This repo holds the app *set* (an
`image.toml` pinning each app to a revision), the manifest fragments those apps
contribute, a small `sync.sh` that vendors everything into a xous-core checkout,
and a handful of patches carrying changes xous-core does not yet have.

It contains **no application code**, but it does contain several patches which are
small diffs against xous-core, kept here so the distro works against a stock
upstream checkout instead of a fork.

![Screenshot](./assets/xous-distro-app-menu.png)


## Layout

```
image.toml        # the app set: name, source, revision
patches/          # xous-core diffs applied by sync.sh (see patches/README.md)
sync.sh           # patch xous-core, vendor apps, place fragments
```

Menu entries are not stored in this repo. `sync.sh` takes each app's fragment
from that app's own repository, or -- for apps that ship inside xous-core --
reads it out of `apps/manifest.json` at the pinned revision (see below).

`sync.sh` requires **git, python3 and jq**. `jq` and `python3` do that
extraction.

## Using it

### 1. Clone xous-core

```sh
cd ~/Code
git clone https://github.com/betrusted-io/xous-core.git
git -C xous-core checkout d47c59d3784e04afaf4e54f150f5d0db562bf224
```

That SHA is `[distro] xous-core-rev` in `image.toml`, and the patches in
`patches/` are developed against it. If you checkout a **branch** such as `dev`
instead, it will drift away from the pin and `sync.sh` will warn; a later
`dev` may also stop accepting the patches.

A branch works if you are happy to re-pin the patches -- `sync.sh` names
any patch that fails to apply.

### 2. Clone the apps you want (optional)

`sync.sh` clones every enabled app for you, so this step is not required. It is
worth doing anyway if you intend to **work on** an app: sync leaves an existing
clone alone (see the caveat below), so a clone you make here is the one it uses.

Apps go in `xous-core/apps/<name>/`, because every app resolves its xous-core
dependencies by relative path (`path = "../../services/gam"`).

The following git clone commands place the repos into the appropriate subdirectories, under `xous-core/apps/`:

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

Again, cloning these repos is optional -- step 3 will clone the (remaining) repos specified by `image.toml` to produce the working image.

### 3. Sync / Patch and build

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

## App repositories

Each app in `image.toml` lives in its own repository, with its own README,
screenshots and license:

| App | Repository |
| --- | --- |
| `edlin` | <https://github.com/plaurent/xous-app-edlin> |
| `email` | <https://github.com/plaurent/xous-app-email> |
| `sidplayer` | <https://github.com/plaurent/xous-app-sidplayer> |
| `ollama-client` | <https://github.com/plaurent/xous-app-ollama-client> |
| `irc-client` | <https://github.com/plaurent/xous-app-irc-client> |
| `localwiki` | <https://github.com/plaurent/xous-app-localwiki> |
| `worldclock` | <https://github.com/plaurent/xous-app-worldclock> |
| `paklis` | <https://github.com/plaurent/xous-app-paklis> |
| `paklman` | <https://github.com/plaurent/xous-app-paklman> |
| `amber` | <https://github.com/plaurent/xous-app-amber> |

`vault` is the exception: it ships inside xous-core itself (`apps/vault/`) and
has no repository of its own, so it is marked `in-tree = true` in `image.toml`.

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

### Apps that ship inside xous-core (`in-tree = true`)

Some apps live in xous-core itself (`apps/vault/`, `apps/mtxcli/`, …). They must
stay there -- they use `path = "../../…"` dependencies and are already workspace
members -- so `image.toml` marks them `in-tree = true` and `sync.sh` does not
clone them:

```toml
[[app]]
name = "vault"
in-tree = true
```

Their menu entry lives in xous-core's *shared* `apps/manifest.json`, not in a
per-app file. Rather than keep a hand-copied duplicate here (which silently goes
stale whenever `xous-core-rev` is bumped), `sync.sh` extracts the block at sync
time with:

```sh
jq --arg n vault '{($n): .[$n]}' apps/manifest.json
```

and reports `fragment: vault <- apps/manifest.json`. If `vault` is missing from
that manifest at the pinned revision, sync fails with an error naming it rather
than building an image with no menu entry.

An `in-tree` app may still ship its own `apps/<name>/manifest.json`; that takes
precedence if present.

## Adding an app

1. Add a `[[app]]` block to `image.toml` with `name`, `repo`, and `rev`
   (or just `name` and `in-tree = true` if it ships inside xous-core).
2. Make sure the app provides a `manifest.json` — in its own repo, or, for an
   in-tree app, as an entry in xous-core's `apps/manifest.json`.
3. Run `./sync.sh <xous-core>` and build.

## Reproducibility and pinning

Two things must be pinned for a given image to be rebuildable:

1. **The xous-core revision** -- `[distro] xous-core-rev`. Use a commit SHA.
   The patches in `patches/` are only tested against this revision; if upstream
   moves, a patch may stop applying, and `sync.sh` will stop with an error
   naming it rather than building something subtly different.

2. **Every app revision** -- each `[[app]] rev`. Use a commit SHA.

`rev = "main"` is accepted (`sync.sh` resolves any branch, tag or SHA), but it
makes the build **not reproducible**: the same `image.toml` checked out next week
gets different code. Pin a SHA once you are publishing an image that anyone else
might rebuild.

To pin the current tips:

```sh
# from a xous-core checkout
git -C <app-clone> rev-parse HEAD      # per app
```

Bump the pins deliberately -- `xous-core-rev` first, then the apps -- and note
that a pinned SHA **must be pushed** to the app's remote. `sync.sh` clones over
the network, so a SHA that only exists locally fails for everyone else with
`cannot resolve revision`.

A signed image also needs an **annotated tag** in the xous-core checkout:
`xous-sign-image` derives the embedded semver from `git describe`. An untagged
clone fails with `SemVer::from_git: no major version`. CI works around this via
`GITHUB_SHA`, but a local fork without annotated tags needs:

```sh
git tag -a v0.10.0 -m "local build baseline"
```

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


## How it works

| Concern | Lives in |
| --- | --- |
| Menu generation, image build | **xous-core** (`xtask`) |
| Merging of fragments into the menu | **xous-core**, via `patches/0000` until it is upstream |
| Each app's manifest fragment + source | **each app's repo** |
| *Which* apps, at *which revisions* | **here** |

Although currently a patch in this repo (0000), the tooling for integrating fragments into the Xous menu
ultimately belongs upstream because menu generation (`generate_app_menus`) runs
in-process during the build and reads the tree it is building -- it cannot be
done from outside that tree. The app set belongs here because it changes for
reasons the tool should not care about.

### `sync.sh` checks out pinned revisions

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
| `0003-lto-thin.patch` | **all apps** — sets `lto = "thin"` in `[profile.release]` |

**0000** — makes `xtask` merge manifest fragments, so out-of-tree apps can appear
in the app menu at all. Without it, apps compile but are invisible in the
launcher. This is the one patch the distro genuinely cannot do without.

**0001** — `Tls::probe()` hardcodes port 443, so an app talking to a TLS service
on any other port (IRC on 6697, Ollama on 11434, IMAPS 993 / SMTPS 465) can never
run the trust-on-first-use flow and fails closed. The patch adds
`Tls::probe_port(host, port)` and makes `probe` a wrapper for `(host, 443)`, so
nothing existing changes behaviour.

**0002** — adds `libs/mail`, a synchronous SMTP/IMAP client with no async
runtime, and registers it as a workspace member. This is new functionality
rather than a fix, so it is a harder sell upstream than 0001.

**0003** — sets `lto = "thin"` in `[profile.release]`, the profile these apps are
validated against on hardware. Fat LTO (the upstream default) links fine too, and
the distro builds either way, but thin is what has been tested **on device**.
This is the only patch that affects every app, so it is worth knowing it applies
even though no single app requires it.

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
