# fragments/

This directory is **empty apart from this README, on purpose.** Nothing here is
used by the current app set — every app in `../image.toml` ships its own
`manifest.json`. Keep the directory so a fallback fragment can be dropped in
when one is needed.

## What goes here

Optional **fallback manifest fragments**, one JSON file per app, named
`<app>.json` to match the app's `name` in `../image.toml`.

An app normally carries its own `manifest.json` in its own repository, and that
is what `sync.sh` uses:

```
<app repo>/manifest.json   -->   <xous-core>/apps/fragments/<app>.json
```

A copy here is used **only when the app repository has no manifest**, for example
an app whose manifest was never split out of a monorepo's shared
`apps/manifest.json`, or a third-party repository you cannot add a manifest to.

In that case `sync.sh` reports `fragment: <app> <- (distro copy)` instead of
`fragment: <app> <- manifest.json`.

If neither source exists, `sync.sh` warns that the app "will not appear in the
app menu" and builds anyway.

## Worked example: `mtxcli`

`mtxcli` lives *inside* xous-core at `apps/mtxcli/`, has 13
`path = "../../…"` dependencies, and has **no `manifest.json` of its own** — its
menu entry is in the monorepo's shared `apps/manifest.json`. It is the kind of
app that needs a fragment here.

**Important: `subdir` does not do what it looks like.** It only tells `sync.sh`
where to *look for a manifest* inside the clone; it does **not** extract a
subdirectory. `sync.sh` clones the whole repository into `apps/<name>/`. Pointing
`repo` at xous-core with `subdir = "apps/mtxcli"` therefore drops an entire
xous-core workspace into `apps/mtxcli/`, and cargo then fails with
`multiple workspace roots found in the same workspace`. So the
`repo = xous-core, subdir = …` shape is **not a working way** to pull `mtxcli`
into an image.

To use an app like `mtxcli`, put it in its own repository — which is what
`xous-app-*` repos exist for — or vendor it by hand into the target tree.

The fragment is still needed in either case. Copied from `apps/manifest.json`:

```json
{
  "mtxcli": {
    "context_name": "Matrix cli",
    "menu_name": {
      "appmenu.mtxcli": {
        "en": "Matrix cli",
        "en-tts": "MATRIX demo",
        "fr": "Matrix messagerie",
        "ja": "シンプルなMATRIXデモ",
        "zh": "基本 MATRIX 演示"
      }
    }
  }
}
```

Given such a file in an app repository that lacks its own manifest, `sync.sh`
reports:

```
sync: fragment: mtxcli <- (distro copy)
```

Without the fragment, sync still succeeds but warns:

```
sync: warning: mtxcli has no manifest.json; it will not appear in the app menu
```

and the build produces a working app that is simply missing from the launcher.
That quiet failure is the main reason to keep this directory documented.

### Watching out for drift

Because the fragment is copied out of the monorepo by hand, it can fall behind
`apps/manifest.json` upstream. Re-check it whenever you bump the `rev` of an app
that relies on a hand-copied fragment.

## Note on direction

`sync.sh` never writes to this directory. It **reads** from here as a fallback
and **writes** to `<xous-core>/apps/fragments/`, which is a different directory
inside the xous-core checkout. Deleting files from here does not remove anything
from a built tree.

## Format

Identical to an app's `manifest.json` — see
[`../patches/README.md`](../patches/README.md) and
`xtask/src/app_manifest_fragments.md` in xous-core once `patches/0000` is
applied. All five locales are required; untranslated strings use the `*EN*`
suffix convention.
