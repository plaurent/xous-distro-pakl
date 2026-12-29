# xous-core patches

Small, ordered patches that `sync.sh` applies to a xous-core checkout before
building. They exist because a few apps need changes inside xous-core libraries
that have no upstream equivalent yet.

This is deliberately **not** a fork. A patch file:

- keeps an otherwise-unmodified upstream checkout usable (just point
  `[distro] xous-core-rev` at a real upstream commit),
- makes the delta reviewable in isolation (a patch is a PR draft),
- fails loudly instead of drifting silently, and
- disappears the moment the change lands upstream — just delete the file.

## Current patches

| Patch | Touches | Needed by |
| --- | --- | --- |
| `0001-tls-probe-port.patch` | `libs/tls/src/lib.rs` | `ollama-client`, `irc-client`, `mail`, `sidplayer` |

### 0001 — `Tls::probe_port`

`Tls::probe()` hardcodes port 443. Any TLS service on another port cannot have
its certificate chain fetched, so the trust-on-first-use modal never runs and the
connection fails closed.

| App | Port | Why 443 is wrong |
| --- | --- | --- |
| `irc-client` | 6697 | IRC over TLS; an IRC server may not listen on 443 at all |
| `ollama-client` | configurable (11434) | Ollama serves TLS on an arbitrary port |
| `mail` | 993 / 465 | IMAPS / SMTPS |
| `sidplayer` | 443 | *works unpatched* — HTTPS only, so it is listed for convenience, not need |

The change adds `probe_port(host, port)` with the existing body, and reduces
`probe` to `probe_port(host, 443)`. Purely additive; `probe`'s behaviour is
unchanged, so it is safe for every existing caller.

**Upstream status: not yet merged.** This is a good first PR: it is small,
additive, and unblocks any app talking to a non-HTTPS TLS service. If it is
merged, delete the patch file.

## How `sync.sh` applies them

- Applied in filename order, from `patches/*.patch`.
- **Idempotent**: if `git apply --reverse --check` succeeds, the patch is already
  present and is skipped, so re-running is safe.
- **Fails loudly**: if a patch neither applies nor is already applied, sync stops
  with a message naming the patch. That is the signal that the upstream code
  moved underneath it.

Patches are `git am`-formatted, so they can be proposed upstream directly:

```sh
cd /path/to/xous-core
git am . ../../xous-distro-pakl/patches/0001-tls-probe-port.patch
```

## Rebasicing a patch after an upstream change

```sh
cd /path/to/xous-core              # at the new target revision
git branch -f patched-base HEAD
git am ../xous-distro-pakl/patches/0001-tls-probe-port.patch
# ... resolve conflicts ...
git format-patch -1 -o ../xous-distro-pakl/patches/   # overwrite the file
```

Then re-run `./sync.sh` to confirm it applies cleanly again.

## Why not a fork or a git dependency?

Both were tried or considered and rejected:

- **A fork** (as sigchat does with `tunnell/xous-core@sigchat-v1.0`) means the
  distro can never track upstream, and every app in the image inherits the fork's
  staleness. It also multiplies: two apps needing two different forks cannot
  coexist in one build.
- **A git dependency** cannot work here: Cargo only honours `[patch.crates-io]`
  at the workspace root, so an out-of-tree app can never patch xous-core for
  itself. This is the constraint that pushes everything toward one tree.

Patches keep the tree upstream-shaped while carrying the minimum delta.
