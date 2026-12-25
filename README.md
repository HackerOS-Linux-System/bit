# bit

Package manager for **H#**, **Hacker Lang** and **HackerScript** (successor of `bytes`).
Written 100% in H#, statically linked. Library index: [`index/repository.json`](https://github.com/HackerOS-Linux-System/bit.io/blob/main/index/repository.json) (in the `bit.io` repository) · website: **bit.io** (`website/`, TypeScript — README, API docs, source browser, releases, offline mode; `npm test` runs the unit tests, `tests/e2e.py` the browser smoke test).

```bash
bit init myapp --lang h#      # h# | hl | hs   (--lib for a library)
cd myapp
bit                           # does everything Bit.hk describes
```

A bare `bit` reads `Bit.hk` → installs missing dependencies → builds with `[default-build]` → optionally runs the result.

## Bit.hk

```
[package]
-> name        => myapp
-> version     => 0.1.0
-> lang        => h#              ;; h# | hl | hs   (several: h#, hs)   default: auto

[layout]                          ;; optional — otherwise auto-detected
-> src => src                     ;; src/ *.h# = H#   |   cmd/ + lib/ *.hcs = HackerScript
-> hl-entry => main.hl            ;; Hacker Lang must be told where its code is

[build]
-> link     => static             ;; the only mode; `dynamic` is rejected
-> target   => h#                 ;; language toolchain: h# | hl | hs   (a platform also works)
-> platform => linux-aarch64      ;; cross-compilation platform
-> mem-mode => ...                ;; passed to h#
-> flags    => ...                ;; extra flags for the compiler

[edition]                         ;; H# ONLY — read when `lang => h#`, ignored (with a warning) for hl / hs
-> edition   => 2026              ;; default edition for files without `using "<year>"` (passed as `h# --edition`)
-> toolchain => 0.9               ;; minimum H#: `h# --version` must report 0.9 or newer (older = error)

[lib]
-> output => hlib                 ;; hlib (default) | so | a | obj

! what a bare `bit` / `bit build` does
[default-build]
! profile: release | debug  (release when the section exists)
-> profile => release
-> target  => h#
! emit: bin | hlib | so | a | obj
-> emit    => bin
-> before  => echo start
-> after   => echo done
! run the result (args => "...")
-> run     => true

[dependencies]
! newest index entry
-> mold => *
! branch / tag / commit
-> tui  => rev v1.0
-> x    => git https://github.com/you/x v2
! a dependency with options is a map (a key is a value OR a map, never both)
-> mine
--> path => ../mine
--> output => a

! custom commands: `bit deploy`
[commands]
-> deploy
--> run => scp cache/build/release/myapp server:/opt/
--> description => Copy the release build to the server
-> hello => echo hello

[hooks]
-> pre-build  => ...
-> post-build => ...

[workspace]
-> members => [core, cli]
```

### Workspace cache

In a workspace there is **one** `cache/`, next to the root `Bit.hk` that declares the members
(not one inside every member's directory). Members keep only their sources and their own `Bit.hk`:

```
my-ws/
├── Bit.hk                 [workspace] -> members => [core, cli]
├── Bit.lock               one lock for all members
├── cache/
│   ├── libs/  source/  env/   shared by all members
│   └── build/
│       ├── core/{debug,release}/…     outputs of member `core`
│       └── cli/{debug,release}/…      outputs of member `cli`
├── core/  (Bit.hk, src/)
└── cli/   (Bit.hk, src/)
```

There is also exactly **one `Bit.lock`** per workspace, at the root next to `cache/` — the members
share it (entries are keyed by library name). A `Bit.lock` left inside a member by an older bit is
ignored with a warning, so an old pin can never override the workspace lock.

`bit` passes `-o` to `h# compile` / `h# lib build`, so under `bit` no `build/` directory is created
anywhere — everything lives in `cache/`. `bit clean` in a workspace removes the root `cache/` (and
the stray per-member `cache/` directories older bit versions left behind).

`Bit.hk` is parsed by the **hk-parser** library (bit.io), so its grammar is hk-parser's: `!` starts a
comment (whole lines only), `-> key => value`, one more dash per nesting level (`-->`, `--->`), arrays
as `[a, b]`.

Toolchain overrides: `BIT_HSHARP`, `BIT_HL`, `BIT_HACKERC`.

### Compilers are installed only when missing

bit never replaces a compiler that is already installed; it fetches one only when none is found
(the language chosen in `Bit.hk` decides which):

| Language | Version comes from | Looked for (first hit wins) | Downloaded from, when missing |
|---|---|---|---|
| H# | `[edition] -> toolchain => 0.9` | `BIT_HSHARP`, `h#` / `hsharp` on `PATH` | `https://github.com/HackerOS-Linux-System/H-Sharp/releases/download/v<toolchain>/hsharp`, saved as `h#` in `cache/env/hsharp-<toolchain>/h#` |
| HackerScript | `[package] -> using => 0.4` | `BIT_HACKERC`, `hackerc` on `PATH` | `https://github.com/HackerOS-Linux-System/HackerScript/releases/download/v<using>/hackerc`, saved in `cache/env/hackerc-<using>/hackerc` |

- An installed `hackerc` is used as it is — even when its version differs from `using` (bit only prints a note).
- An installed `h#` older than `toolchain` is still an error (see `toolchain` above); bit does not overwrite it.
- Offline (`BIT_OFFLINE=1`) with no compiler installed is an error. Without `toolchain` / `using` there is no
  version to fetch, so bit just says how to install the compiler.
- `BIT_HSHARP_RELEASES` / `BIT_HACKERC_RELEASES` replace the release root (mirrors, tests).

## Where a library comes from — repositories, directories, files

A `target` in `index/repository.json` (also `bit install <spec>` and `git =>` dependencies) is not
limited to a whole git repository:

| `target` | what is installed |
|---|---|
| `https://github.com/org/repo` | the whole repository |
| `https://github.com/org/repo/tree/v1.2/crates/x` | **one directory** of it, at ref `v1.2` |
| `https://github.com/org/repo#crates/x` | the same, fragment spelling (also `"dir": "crates/x"`) |
| `https://github.com/org/repo/blob/main/src/x.h#` | **one file** of it (also `"file": "src/x.h#"`) |
| `https://raw.githubusercontent.com/org/repo/main/x.hl` | a file, downloaded as it is |
| `https://example.org/dl/x.h#` | any https url that ends in a source file (`"type": "file"` forces it) |
| `/path/dir`, `./dir`, `~/dir`, `file:///dir` | a directory on disk (copied); a path to a file works too |

`tree/blob/raw` urls of GitHub, GitLab (`/-/tree/…`), Codeberg/Gitea (`/src/branch/…`) and Bitbucket
(`/src/<ref>/…`) are understood. The segment after `tree/` is the ref; a branch with a `/` in its name
needs the explicit `rev` + `dir` keys. A branch `main` / `master` / `HEAD` in a url means "the default
branch" (no pin). A `#` that ends a file name (`x.h#`) is part of the name; `%23` also works.

```json
{ "name": "libhammer", "target": "https://github.com/HackerOS-Linux-System/hammer/tree/main/libhammer", ... }
{ "name": "colors",    "target": "https://github.com/org/mono", "dir": "libs/colors", "rev": "v1.0.0", ... }
{ "name": "util",      "target": "https://github.com/org/repo/blob/v1.0.0/src/util.h#", ... }
```

* **Directory / file of a repository** are fetched with a sparse, blob-less clone (only that path is
  downloaded; older git or servers fall back to a normal clone). The commit, tag ranges, `Bit.lock`
  (`dir`) and checksums work as for a whole repository.
* **A single file** becomes a tiny library: the file plus a generated `Bit.hk`
  (`lang` from the extension — `.h#`, `.hl`, `.hcs`; `[layout] lib-entry` = the file).
* **Downloads and local paths** have no commit: the content hash (40 hex chars) is the version id.
  Local paths work offline; they are meant for development, not for the public index (CI requires https).
* `bit install` / `bit upgrade` of a library installed this way remember the directory/file.

## Repository

```
src/        bit (H#): main, cli, help, build, installer, locator, bitpkg, workflow, project, index, lock, checksum, hk, ui, util, scaffold, commands, semver, net, task, native
scripts/    CI: build-new-package.lua, test-package.lua, validate-index.lua (+ common.lua, bootstrap-ci.sh)
website/    bit.io — TypeScript, built with tsc → dist/
index/      repository.json
.github/workflows/
  build.yml               build bit (release, static) + release binary on tags
  test.yml                CI scripts, h# check of every module, bit end-to-end smoke test
  build-new-package.yml   build library entries added/changed in index/repository.json
  test-package.yml        check/build/test the libraries of the index (weekly + on changes)
  build-website.yml       build & deploy bit.io
```

## Dependencies, versions and lock files

```
[dependencies]
-> regex => ^1.2                ! newest v1.x tag of the library (>= 1.2.0, < 2.0.0)
-> tui   => ~1.2.3              ! >= 1.2.3, < 1.3.0
-> json  => >=1.0 <2.0
-> mold  => 1.x                 ! also 1.2.x, =1.2.3, *
-> old   => rev v0.9.1          ! exactly this tag / branch / commit
-> mine
--> git => https://github.com/you/mine     ! options as a map ...
--> version => ^0.3                          ! ... a range for a git dependency
```

Ranges are resolved against the library's git tags (`v1.2.3` or `1.2.3`; pre-releases are ignored).
The result is written to the project's **`Bit.lock`** (a pretty-printed JSON array: name, resolved tag, commit,
checksum, and the range it came from). Commit it.

| command | does |
|---|---|
| `bit install` | installs the dependencies; a locked entry that was resolved from the same range is reused |
| `bit install --locked` | exactly what `Bit.lock` says — fails if a dependency is missing from it (CI) |
| `bit outdated` | locked → newest-in-range → newest overall, for every dependency |
| `bit upgrade [name]` | re-resolves the ranges, fetches the newest matches, rewrites `Bit.lock` (`--dry-run` = `outdated`) |
| `bit migrate [--check]` | rewrites an old-syntax `Bit.hk` and old lock files (`--check`: change nothing, exit 1 if needed) |

Old `Bit.hk` files (`;;` comments, `key = value`, a value plus `-->` sub-keys) are still read, in
compatibility mode with a warning; old lock files are converted the first time they are read
(the previous copy is kept as `<lock>.old`).

## Native parts

A library with native code says how to build it:

```
[build]
-> native          => cargo build --release --lib
-> native-lib-path => target/release            ! default for cargo: target/release
-> native-skip-if  => target/release/libhk_parser.a   ! dependencies: skip when present
```

Before `bit build` compiles anything, it builds the native part of the project and of every
dependency (transitively; dependencies once, the project every time), and exports all
`native-lib-path` directories on `LIBRARY_PATH`. With `--platform` and a `cargo` command,
`--target <triple>` is added automatically.

## `.bit` packages — prebuilt libraries (SquashFS)

Cargo ships a `.crate` (a tarball of *sources*): it has to be unpacked and **every dependency is compiled on your
machine**. bit has its own format instead: a **`.bit`** is a **SquashFS image holding the library already compiled**.
It is **never unpacked** — bit mounts it read-only (squashfuse, no root needed; or a loop mount as root) — and nothing
is compiled, so a fresh `bit install` is a download plus a mount.

```
mylib-1.2.0-linux-x86_64.bit          (+ mylib-1.2.0-linux-x86_64.bit.sha256)
├── mylib.hlib  →  .bit/out/mylib.hlib      compiled library (+ libmylib.a / .so / mylib.o if asked for)
├── Bit.hk, src/…                           sources (optional) — `use "bit -> mylib"` keeps working
├── README.md  LICENSE  docs/               (optional)
└── .bit/package.hk  .bit/SHA256SUMS        commit, platform, compiler, checksum of every file
```

The layout is exactly what the H# compiler already searches in an installed library (`<lib>/<name>.hlib`,
`<lib>/.bit/out/`), so `use "hlib -> mylib"` finds it with no compiler change.

**Where it comes from.** bit assumes the package is an asset of the library's **GitHub (or Codeberg) release**:
`<repo>/releases/download/<tag>/<name>-<version>-<platform>.bit`. `bit pack` produces it, you attach it to the release.

```sh
# author
bit pack                          # builds the library, writes dist/<name>-<version>-<platform>.bit + .sha256
bit pack --platform linux-aarch64 --out dist
gh release upload v1.2.0 dist/*   # a ready workflow: scripts/templates/release-bit.yml

# user
bit install --prebuilt mylib      # release asset if there is one, otherwise build from source
bit install --prebuilt-only mylib # never build from source
bit pkg                           # installed .bit packages and whether they are mounted
bit pkg mount --all               # mounts are gone after a reboot; bit re-opens them by itself on install/build
bit pkg info|ls|verify FILE.bit   # inspect without unpacking          bit pkg extract FILE.bit [dir]  (escape hatch)
```

Turn it on for a project in **Bit.hk**, or per command (`--prebuilt`, `--prebuilt-only`, `--no-prebuilt`), or for the
user (`bit settings set prebuilt auto`, `BIT_PREBUILT=off|auto|only`). Precedence: flag / environment / `bit settings`
> `[prebuilt]` > off.

```
[prebuilt]                          ! consumer side — applies to [dependencies]
-> enable   => true
-> mode     => auto                 ! auto = fall back to source · only = never build from source
-> asset    => {name}-{version}-{platform}.bit
-> platform => linux-x86_64         ! default: this machine
-> verify   => auto                 ! auto = check <asset>.sha256 when present · require · off
-> mount    => auto                 ! auto | fuse | kernel | extract (extract = unpack, last resort)

[pack]                              ! author side — what `bit pack` puts in the .bit
-> contents    => [hlib, sources, docs]   ! hlib a so obj sources docs
-> compression => zstd              ! zstd | xz | gzip | lz4 | lzo
-> level       => 15
-> block-size  => 131072
-> output      => dist
-> files       => [data/extra.bin]

[dependencies]
-> tui => ^1.2
-> mine
--> git => https://github.com/you/mine
--> prebuilt => false               ! this one is always built from source
```

`bit pack` needs `mksquashfs` (squashfs-tools); using a package needs `squashfuse` **or** squashfs-tools (`unsquashfs`) —
or run bit as root for a kernel loop mount. A package is recorded in `bit.lock` with `output = bit` and the sha256 of
the image; `bit verify` re-checks it. Only libraries that are not in a sub-directory of their repository can be packed.

## Network

Every clone / `ls-remote` / index download goes through one policy:

| | |
|---|---|
| retries | `BIT_RETRIES` (default 3), exponential back-off 2s, 4s, 8s |
| timeout | `BIT_TIMEOUT` seconds (default 120; stalled connections are cut, git never prompts) |
| offline | `--offline` or `BIT_OFFLINE=1`: installed libraries + cached index only; `Bit.lock` pins make ranges resolvable offline |
| freshness | `BIT_FRESH=off` skips the "is there a newer commit?" question (one `git ls-remote`) that `bit install` asks for libraries that follow a branch |
| parallel | `--jobs N` / `BIT_JOBS` (default 4): missing dependencies are cloned concurrently, then installed in order |
| feedback | a spinner (with git's clone percentage) for clones and every build step — plain lines in CI or with `--verbose` |

## Index policy

`index/repository.json` entries added from now on (or whose `target` changes) must carry a pinned
`rev` — a version tag or a full commit id, not a branch — and may carry `checksum`
(`sha256:<64 hex>`). `scripts/validate-index.lua` enforces it (in `build-website.yml` and
`test.yml`); older unpinned entries only warn. Pull requests from forks that touch the index
wait for a maintainer to approve the `external-packages` environment before
`build-new-package.yml` / `test-package.yml` build their code.

## Building bit itself

bit is written in H# and built on these libraries, none of which is re-implemented inside bit:

| what | where it comes from |
|---|---|
| `.hk` manifests | **hk-parser** (`bit-io/hk-parser`; Rust staticlib with a C ABI, linked with `extern static`) |
| progress bars | **progress-bar** (`bit-io/progress-bar`, pure H#) |
| colours of `bit help` / `bit --version` | **colors** (`bit-io/colors`, pure H#: named colours, gradients; honours `NO_COLOR`, `TERM=dumb`, `COLORTERM`, downgrades to 256/16 colours) |
| JSON | H# `std -> json` (in compiled H# it reads flat objects only, so `bit.lock` is a list of flat objects and the index is cut into one chunk per library before `json::get_str`) |

`scripts/bootstrap-ci.sh` sets everything up: it installs H# with the official
`install-utils.sh` + `install.sh` from the H-Sharp repository, puts hk-parser, progress-bar, nidus and colors in
`~/.hackeros/H#/build/cache/packages/` and builds `libhk_parser.a` (add it to `LIBRARY_PATH`). Then:

```sh
bash scripts/bootstrap-ci.sh
h# compile src/main.h# -o cache/build/release/bit --release
```

## H# editions and toolchain (`[edition]`)

For `lang => h#` projects the optional `[edition]` section pins two things:

```
[package]
-> lang => h#

[edition]
-> edition   => 2026     ;; default edition for source files that don't say `using "2026"`
-> toolchain => 0.9      ;; minimum H# version
```

- **`edition`** is handed to `h#` as `--edition <year>` for `bit build`, `check` and `test`
  (and to `h# lib build`, which records it in the `.hlib` manifest). A file's own `using "<year>"`
  still wins for that file; a dependency keeps *its own* `[edition]`. Without the key, `h#` uses the
  newest edition it knows. A malformed value (`2O26`, `26`) is reported by bit, naming `Bit.hk`;
  an edition the compiler doesn't know is reported by `h#` with the list of supported ones.
- **`toolchain`** is a *minimum*, not a pin. Before building, checking or testing, bit runs
  `h# --version` (honouring `BIT_HSHARP`) and compares: the same version or a **newer** one is fine,
  an **older** one stops the build with
  `this project needs H# 1.1 or newer (toolchain => 1.1), but `h# --version` reports 0.9.0`.
  Values are plain versions (`1.1`, `v1.1.2`) — ranges are not accepted here.
- Both keys apply **only to H#**. With `lang => hl` / `hs` (or no `lang`), the section is ignored and
  `bit check` / `bit build` say so. `bit new` writes `[edition] -> edition => 2026` for H# projects.

## Features (`[features]`, `--features`)

Features switch parts of your code and optional dependencies on or off **without rewriting anything**: bit resolves them
and starts the compiler with the final list (`h# compile ... --features fast,simd`). Nothing is generated into `src/`
(older bit versions wrote `src/bit_features.h#`; bit deletes that file when it finds it).

```
! whole-line comments start with `!`
[features]
-> default => [fast]
-> fast => [simd, dep:silver]
-> simd => []
-> tls => []

[dependencies]
-> silver
--> optional => true
```

`default` is what is on when nothing is asked for (`--no-default-features` turns it off); the other keys list the features
they switch on, and `dep:<name>` pulls in an optional dependency (built only then).

```bash
bit build --features fast,simd     # comma or space separated
bit build -F fast -F tls           # repeatable;  --features=fast,tls  works too
bit build --all-features           # every feature and optional dependency
bit build --no-default-features    # without `default`
bit features                       # list them (and report mistakes in the table)
bit build -v                       # shows the exact `h# ... --features ...` command
```

In H# code (needs an H# that lists `--features` in `h# compile --help`; bit says so when it does not):

```
#[cfg(feature = "fast")]                  ;; items, impl/trait members, struct fields, enum variants, `use`, statements
fn path() is ... end
#[cfg(not(feature = "fast"))]             ;; also all(..), any(..)
fn path() is ... end

if feature_enabled("tls") is ... end       ;; a bool literal, decided at compile time
let on: [string] = enabled_features()     ;; every enabled feature
```

Rules: a requested name that is neither a feature nor an optional dependency is an error; `[features]` is validated
(unknown requirements, `dep:x` of a dependency that is not optional, bad names). In a workspace a requested feature only
applies to the members that declare it. A dependency is built with **its own** `default` features — never with the list of
the package that uses it. Every other language sees `BIT_FEATURES=fast,simd` (and `BIT_FEATURE_DEPS`) in the environment
of compilers and hooks.

## What is new in 0.5 — incremental builds, remembered libraries, `--daemon`

### Builds that are skipped when nothing changed

bit remembers what it built. After every **successful** build of a member / language it writes a stamp
(`cache/state/<member>-<profile>-<lang>-<opts>.stamp`) holding one hash for each of the things the result depends on:

| component | what goes into it |
|---|---|
| sources | every file of the project (path + content) except `cache/`, `.bit/`, `target/`, `.git/`, `node_modules/`, `dist/`, `Bit.lock` and nested projects |
| dependencies | git/index libraries: checksum + their compiled archive; registry packages: locked checksum; `path` dependencies: their whole tree + archive |
| options | profile, language, platform, `--emit`, `--bin`, `--ffi`, `--sign`, features, edition, `[build] flags` |
| compiler | path and `--version` of `h#` / `hackerc` / `hl` |
| environment | `HSHARP_EDITION`, `RUSTFLAGS`, `CFLAGS`, `CXXFLAGS`, `LDFLAGS`, `CC`, `CXX` |

plus size and mtime of every file the build produced. If all of it is unchanged the build prints `up to date` and
compiles nothing (hooks, native parts and generators are skipped too); otherwise bit says why it rebuilds
(`sources changed`, `dependencies changed`, `compiler changed`, `output … is missing or was modified` …).
A failed build never writes or replaces a stamp — so in a workspace where member 5 fails, members 1–4 stay built, and
after you fix 5 only 5 (and what depends on it) is compiled.

```
bit                     # nothing changed → "workspace built 0.15s  (0 built, 2 up to date)"
bit --rebuild           # ignore the stamps for this run (they are rewritten afterwards)
bit --no-incremental    # no stamps at all           (settings: bit settings set incremental off)
```

### Libraries are not downloaded or built again

* **Dependencies as a unit.** After a fully successful install bit stores `cache/state/deps-*.stamp`
  (what Bit.hk/Bit.lock ask for + what is installed and compiled). While both still match, `bit build` does not run
  `git ls-remote`, resolve ranges, hash library trees, inspect archives or look for cross-language facades — whatever
  fails later in the build, the next run starts from here. `bit install --force`, `bit upgrade`, `--no-lock` and `--locked` always do the full work.
* **Installed copies know who they are.** Every copy has `.bit/installed.json` (its lock entry) and `.bit/pristine`
  (checksum of the files as fetched). If the global `bit.lock` is missing — a fresh container, another user, a CI cache
  that kept only `cache/` with `[directories] file => project` — bit *adopts* the copy instead of cloning it again.
  The entry is also written **before** the library is compiled, so a failed compile or a killed process no longer
  forgets a library that was already downloaded.
* **A compiled library is never wiped by its own build output.** "Are these the files I already have?" is answered from
  `.bit/pristine`, not by hashing a directory that a native build (`target/`, caches) has since changed.
* Path dependencies (also workspace members used as dependencies) are rebuilt by the same stamps instead of a
  "file newer than archive" guess, and an unchanged archive keeps its mtime so dependents are not invalidated.
* `Bit.lock` and the global `bit.lock` are rewritten only when their content changes, and are now pretty-printed (a JSON array, one indented object per library); locks written by older bit versions are read as before and converted on the next save.

### `--daemon` (optional)

```
bit --daemon              # or: bit build --daemon / bit run --daemon
bit daemon [status|start|stop|restart|log] [--all]
```

Without `--daemon` bit never starts, contacts or leaves a background process. With it, one daemon per project/workspace
trades CPU and memory for waiting time:

* **builds ahead** — after your first `bit --daemon` it watches the sources (project, members and `path` dependencies,
  by stat — nothing is read) and, a moment after they change, runs the same build in the background at `nice 10`;
* **answers at once** — when you ask and nothing changed since a finished build, the answer is immediate; a failed
  build is replayed (same error, nothing recompiled); a request that arrives while the background build of the same
  thing runs simply joins it;
* **parallel members** — independent workspace members are compiled at the same time, in waves of the dependency graph,
  at most `--jobs` (default 4) at once; dependencies of all members are installed first, one member after another;
* **stops by itself** after `BIT_DAEMON_IDLE` minutes without a request (default 20, `0` = never; `bit settings set daemon-idle 5`).

The daemon only runs ordinary `bit build`s (the same stamps, outputs and `Bit.lock`), so results do not depend on it; if it cannot be
started (no `setsid`) or dies, bit builds in the foreground. Its files live in `~/.hackeros/bit/daemon/<key>/` (`daemon.log`). Linux only.

Tests: `scripts/test-incremental.sh path/to/bit` (add `BIT_TEST_NETWORK=1` for the library-adoption check).

## Where libraries live, and what runs before the build (`[directories]`)

Available for **every** language (`h#`, `hl`, `hs`):

```
[directories]
-> file         => default      ! default | home | root | project
-> before-build => gen.sh       ! a script, a command line, or a list: [gen.sh, "cargo build -p bindings"]
```

| `file` | libraries are |
|---|---|
| `default` | as before: in `~/.hackeros/libs` (the home of whoever runs bit — `/root/…` for root), linked into `<project>/cache/libs/` |
| `home` | always in the current user's `~/.hackeros/libs` |
| `root` | always in `/root/.hackeros/libs` |
| `project` | **only** inside the project: `<project>/cache/libs/<name>/` holds the sources directly — no `<id>/` level, no `current` link, nothing installed or linked anywhere else |

An explicit `BIT_HOME` in the environment beats `file`. An unknown value is an error that suggests the closest one.

### How an installed library is named, and when it is downloaded again

A library lives in `<libs>/<name>/<id>/`, where `<id>` is the first 12 hex digits of the **sha256 of its files** (the same checksum that `Bit.lock` and `bit verify` use) — not a commit id. `<name>/current` links to the copy bit resolves, and `version` in the lock records the `<id>`. Consequences:

- the same files always land in the same directory, whatever commit, tag or URL they came from; a new commit that changed nothing in the library keeps the installed copy (and what was built in it);
- a directory whose files were changed no longer matches its own name, and `bit verify` says so;
- a `.bit` package is named after the sha256 of its image.

When bit downloads again:

| situation | what bit does |
|---|---|
| pinned to a tag or a commit id | the installed copy is the answer — no network |
| no rev, or a branch | one `git ls-remote`: a newer commit is downloaded, otherwise nothing (`BIT_FRESH=off` or `--offline` skips the question) |
| `bit upgrade` | asks the same question of every library, tag-pinned ones included, and fetches only what changed |
| `bit install --force` | always fetches and replaces |
| `Bit.lock` has an entry | `bit install` reproduces the locked commit; `bit upgrade` moves it |

`bit outdated` also reports a dependency that follows a branch when the branch has new commits. `bit clean` removes every copy except the one the lock points to.

**`before-build`** tells bit what to run *before* it builds the project (before `pre-build` and before the native
part) — generating bindings for a Rust / C / other native part, for example. It runs in the project root; a script
is started by its extension (`.sh .bash` → bash, `.zsh`, `.h#` → `h# preview`, `.hl`, `.py`, `.lua`, `.js`, `.rb`, `.pl`),
any other file runs itself if executable (else `sh`), and anything that looks like a command line runs as written.
A missing script, or a non-zero exit, stops the build. For a library this also runs when bit builds it after
`bit install`.

## Manifest diagnostics (nidus)

`Bit.hk` problems are shown with **nidus** (bit.io) — the offending text underlined, an error code, a hint —
instead of being swallowed:

```
error[bit::hk::unexpected_symbol]: unexpected `$` in Bit.hk
warning[bit::hk::unknown_option]: unknown option `versoin` in [package]      did you mean `version`?
warning[bit::hk::unknown_section]: unknown section [dependancies]              did you mean `dependencies`?
error[bit::hk::bad_value]: `hmoe` is not a valid value for `file` in [directories]
```

Errors (stray symbols, unclosed `[` / `"`, missing `=>`, bad nesting, invalid values) stop the command; warnings
(unknown section or option, duplicates, the old `;;` / `key = value` syntax) are shown and ignored. Every
manifest is reported once per run.

The diagnostics are produced in a **child process** (`bit __hk-diag <Bit.hk>`, an internal command), so a failure in
the renderer can never take `bit` down: if the nidus child fails, bit falls back to a plain layout (`bit __hk-lint`),
and as a last resort prints a single line. `BIT_HK_DIAG=inproc` renders in-process instead — handy when debugging
the renderer itself.

## Target `wasm` (H# → WebAssembly)

```
bit --target wasm            # bare bit, flags win over [default-build]
bit build --target wasm      # the same, explicitly (-t wasm, --platform wasm)
bit run --target wasm        # builds, then runs app.js in node
```

H# translates to C++, so a wasm build is made by `emcc`. No distro packages Emscripten, so bit keeps an
emsdk per project and sets it up the first time a wasm build asks for it:

```
git clone https://github.com/emscripten-core/emsdk.git cache/env/emsdk
cd cache/env/emsdk && ./emsdk install latest && ./emsdk activate latest
```

bit then tells H# where it is (`HSHARP_EMSDK`, for the commands bit starts — nothing is written to
`.bashrc`, `.profile` or any other shell file, `emsdk_env.sh` is never sourced). An Emscripten that is
already there is used instead of a download: `HSHARP_EMCC`, `HSHARP_EMSDK`, an activated `$EMSDK`,
`~/.hackeros/env/emsdk`, or `emcc` + `em++` on `PATH`. Offline, bit says so instead of trying to clone.

Output: `cache/build/<profile>/<name>.js` + `<name>.wasm`. Browser bindings (DOM, events, timers,
storage, fetch, canvas) come from the `wasm` library:

```
[default-build]
-> target => wasm

[dependencies]
-> wasm => newest
```

## Biblioteki z innych języków (.hlib)

- `bit` buduje zależność jej własnym kompilatorem (HackerScript / Hacker Lang / H#), niezależnie od języka projektu.
- Biblioteka zainstalowana bez kompilatora jest dobudowywana przy następnym `bit` (wcześniej: „already installed” i brak `.hlib`).
- Biblioteki HackerScript są przed spakowaniem spłaszczane (`include <x>` wklejane w miejscu) i budowane z `--name`.
- `bit hlib [list|inspect|verify|build|path] [nazwa|plik.hlib]` — podgląd i naprawa archiwów `.hlib`.

## HackerScript na Androida

`bit init <nazwa> --lang android`, potem `bit build`, `bit check`, `bit run`.
Projekt rozpoznawany jest po sekcji `[android]` w `Bit.hk` albo katalogu `app/src/main/hcs`.
`bit` deleguje do `hackerc`, który zarządza Gradle (HackerScript `docs/ANDROID.md`).
Zależności Maven wpisuje się w `[android-dependencies]`.
