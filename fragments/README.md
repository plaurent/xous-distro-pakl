# fragments/

Fallback **manifest fragments**, one JSON file per app, named `<app>.json` to
match the app's `name` in `../image.toml`.

An app normally carries its own `manifest.json` in its own repository, and that
is what `sync.sh` prefers:

```
<app repo>/manifest.json   -->   <xous-core>/apps/fragments/<app>.json
```

A copy here is used **only when that file is absent**, which is currently true
of every app whose menu entry was never split out of xous-core's shared
`apps/manifest.json`. In that case `sync.sh` reports:

```
sync: fragment: vault <- (distro copy)
```

instead of `fragment: <app> <- manifest.json`. If neither source exists, sync
still succeeds but warns that the app "will not appear in the app menu" — the
build works, the app is just missing from the launcher. That quiet failure is
why this directory is documented.

## Worked example: `vault`

`vault` is the live example. It ships **inside** xous-core at `apps/vault/`, has
14 `path = "../../…"` dependencies, and its menu entry lives in the monorepo's
shared `apps/manifest.json` rather than in a file of its own. So:

- `image.toml` marks it `in-tree = true` — there is nothing to clone, and it
  follows `[distro] xous-core-rev` like the rest of the tree;
- it still needs a fragment here, because nothing ships one alongside it.

```json
{
    "vault": {
        "context_name": "Key Vault",
        "menu_name": {
            "appmenu.vault": {
                "en": "Key Vault",
                "en-tts": "Key Vault",
                "fr": "Coffre de clés",
                "ja": "キーボールト",
                "zh": "密钥库"
            }
        },
        "submenu": 1
    }
}
```

`"submenu": 1` is not optional here: it is what emits `APP_MENU_0_VAULT`, which
`apps/vault/src/submenu.rs` refers to. Dropping it breaks the build.

### Why an in-tree app cannot just be cloned

Pointing `repo` at xous-core and cloning `vault` into `apps/vault/` would nest a
second workspace, and cargo aborts with:

```
error: multiple workspace roots found in the same workspace
```

`subdir` does not solve this — it only tells `sync.sh` where to *look for a
manifest* inside a clone; it never extracts a subdirectory. Hence the `in-tree`
flag. To pull in a *different* monorepo app this way, add `in-tree = true` and a
fragment; to pull in an app that has its own repo, use a normal entry.

## Watching out for drift

A fragment here is a hand-copied snapshot of a block in xous-core's
`apps/manifest.json`, so it can fall behind upstream. Re-check it whenever you
bump `[distro] xous-core-rev`. For `vault` specifically, compare against:

```sh
python3 -c "import json;d=json.load(open('apps/manifest.json'));print(json.dumps({k:v for k,v in d.items() if k=='vault'},indent=4))"
```

## Note on direction

`sync.sh` never writes to this directory. It **reads** from here as a fallback
and **writes** to `<xous-core>/apps/fragments/`, a different directory inside the
xous-core checkout. Deleting files from here does not remove anything from a
built tree; the next sync simply stops installing the fragment.

## Format

Identical to an app's `manifest.json` — see [`../patches/README.md`](../patches/README.md)
and `xtask/src/app_manifest_fragments.md` in xous-core once `patches/0000` is
applied. All five locales are required; untranslated strings use the `*EN*`
suffix convention.
