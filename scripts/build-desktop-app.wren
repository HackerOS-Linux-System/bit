import "host" for Host
import "common" for C
import "buildkit" for Kit

var Root = C.scriptDir + "/.."
var App = Root + "/app/desktop"
var Src = App + "/src"
var Data = App + "/data"
var Pack = App + "/packaging"
var Binary = App + "/cache/build/release/bit-io-desktop"
var IndexFile = Root + "/index/repository.json"
var Icon = Root + "/images/icon.png"
var License = Root + "/LICENSE"
var AppName = "bit-io-desktop"

var Opts = {
  "command": null, "out": C.env("DESKTOP_OUT_DIR", "dist/desktop"), "prefix": "/usr/local",
  "skipBuild": false, "sync": true, "quiet": false
}

var Args = Host.args
var I = 0
while (I < Args.count) {
  var a = Args[I]
  if (a == "--out" || a == "--prefix") {
    I = I + 1
    if (I < Args.count) Opts[C.sub(a, 2)] = Args[I]
  } else if (a == "--skip-build") {
    Opts["skipBuild"] = true
  } else if (a == "--no-sync") {
    Opts["sync"] = false
  } else if (a == "--quiet") {
    Opts["quiet"] = true
  } else if (a == "-h" || a == "--help") {
    Opts["command"] = "help"
  } else if (Opts["command"] == null && !a.startsWith("-")) {
    Opts["command"] = a
  } else {
    Host.err("unknown option: %(a)\n")
    Host.exit(2)
  }
  I = I + 1
}
Kit.quiet = Opts["quiet"]

// shared inputs are at the end: the app keeps no icon / index of its own
var Required = [
  "app/desktop/Bit.hk",
  "app/desktop/.gitignore",
  "app/desktop/README.md",
  "app/desktop/src/main.h#",
  "app/desktop/src/util.h#",
  "app/desktop/src/jsonx.h#",
  "app/desktop/src/hk.h#",
  "app/desktop/src/model.h#",
  "app/desktop/src/store.h#",
  "app/desktop/src/markdown.h#",
  "app/desktop/src/highlight.h#",
  "app/desktop/src/langs.h#",
  "app/desktop/src/apidoc.h#",
  "app/desktop/src/diff.h#",
  "app/desktop/src/state.h#",
  "app/desktop/src/load.h#",
  "app/desktop/src/ui.h#",
  "app/desktop/src/screens.h#",
  "app/desktop/data/docs.md",
  "app/desktop/packaging/bit-io-desktop.desktop",
  "app/desktop/packaging/bit-io-desktop.sh",
  "index/repository.json",
  "images/icon.png"
]

class Desktop {
  static arch() {
    var m = C.capture("uname -m")
    if (m == "x86_64" || m == "amd64") return ["x86_64", "amd64"]
    if (m == "aarch64" || m == "arm64") return ["aarch64", "arm64"]
    return [m, m]
  }

  static expandHome(p) { p.startsWith("~") ? C.env("HOME", "") + C.sub(p, 1) : p }

  // `[package] <key> => value` of app/desktop/Bit.hk
  static manifest(key) { C.manifestValue(Kit.read(App + "/Bit.hk") || "", key) }
  static version() { C.env("BIT_VERSION_NAME") || Desktop.manifest("version") || "0.5.0" }

  // ── sync: index snapshot + icon (generated at build time, never committed) ──

  static sync() {
    C.ensureIndex(IndexFile)
    if (!C.fileExists(IndexFile)) Kit.fail("missing " + IndexFile)
    if (!C.fileExists(Icon)) Kit.fail("missing " + Icon)
    C.group("Copy the index snapshot and the icon into app/desktop/data")
    if (Kit.have("jq")) {
      if (!C.run("jq -e '.libraries | type == \"array\" and length > 0' " + C.sq(IndexFile) + " >/dev/null 2>&1")) {
        C.warning("index/repository.json is not strict JSON - the app still parses it, but fix the file")
      }
    }
    Kit.must("mkdir -p " + C.sq(Data))
    Kit.must("cp " + C.sq(IndexFile) + " " + C.sq(Data + "/repository.json"))
    Kit.must("cp " + C.sq(Icon) + " " + C.sq(Data + "/icon.png"))
    C.endgroup()
  }

  static maybeSync() {
    if (Opts["sync"]) Desktop.sync()
  }

  // ── check ──────────────────────────────────────────────────────────────────

  static bad(msg) {
    C.error(msg)
    __problems = __problems + 1
  }

  // every non-empty output line of a grep is one problem
  static forbid(command, message) {
    var n = 0
    for (l in C.lines(command)) {
      if (l != "") {
        Desktop.bad(message + l)
        n = n + 1
      }
    }
    return n
  }

  static ok(count, text) {
    if (count == 0) Kit.say("  ok       %(text)\n")
  }

  // lines of a manifest or source that set `key` to something starting with `value`
  static sets(text, key, value) {
    return text.split("\n").any {|line|
      var e = C.entry(line)
      return e != null && e[0] == key && e[1].startsWith(value)
    }
  }

  static check() {
    C.ensureIndex(IndexFile)
    __problems = 0
    var src = C.sq(Src)

    C.group("Desktop app layout")
    for (rel in Required) {
      if (C.fileExists(Root + "/" + rel)) {
        Kit.say("  ok       %(rel)\n")
      } else {
        Desktop.bad("missing " + rel)
      }
    }
    C.endgroup()

    C.group("Rules")
    // 1. One Bit.hk: H#, depends on gui.
    var hk = Kit.read(App + "/Bit.hk") || ""
    var before = __problems
    if (!Desktop.sets(hk, "lang", "h#")) Desktop.bad("app/desktop/Bit.hk: [package] lang must be h#")
    var at = hk.indexOf("[dependencies]")
    var deps = at < 0 ? "" : C.sub(hk, at + 14).split("[")[0]
    if (!Desktop.sets(deps, "gui", "")) Desktop.bad("app/desktop/Bit.hk: [dependencies] must list gui")
    Desktop.ok(__problems - before, "Bit.hk: H# program, depends on gui")

    // 2. gui only through hlib: no extern, no HackerScript adapters, `use "hlib -> gui"` where it is called.
    var n = Desktop.forbid("grep -rnE '^[[:space:]]*extern[[:space:]]' " + src + " --include='*.h#'",
                           "extern declaration (use hlib instead): ")
    n = n + Desktop.forbid("find " + C.sq(App) + " -name '*.hcs' -o -name '*.hl' 2>/dev/null",
                           "adapter file in the desktop app (the gui API is used directly): ")
    var declared = {}
    for (f in C.lines("grep -rlE '^use \"hlib -> gui\"' " + src + " --include='*.h#'")) declared[f] = true
    for (f in C.lines("grep -rlE '\\b(app_new|App_frame1|Element_set_)' " + src + " --include='*.h#'")) {
      if (f != "" && !declared.containsKey(f)) {
        Desktop.bad("%(f) calls the gui API but has no `use \"hlib -> gui\"`")
        n = n + 1
      }
    }
    Desktop.ok(n, "gui is used only through `use \"hlib -> gui\"` (no extern, no adapters)")

    // 3. Version: Bit.hk and the VERSION constant of main.h# agree.
    var main = Kit.read(Src + "/main.h#") || ""
    var marker = "const VERSION: string = \""
    var start = main.indexOf(marker)
    var constant = start < 0 ? null : C.sub(main, start + marker.bytes.count).split("\"")[0]
    var declaredVersion = Desktop.manifest("version")
    if (constant == null || constant == "") {
      Desktop.bad("app/desktop/src/main.h#: no `const VERSION: string = \"...\"`")
    } else if (constant != declaredVersion) {
      Desktop.bad("version mismatch: Bit.hk says %(declaredVersion), main.h# says %(constant)")
    } else {
      Kit.say("  ok       version %(declaredVersion) in Bit.hk and main.h#\n")
    }

    // 4. Known H# 0.9 pitfalls the sources are written around.
    n = Desktop.forbid("grep -rnE '\\b(if|while)\\b.*(==|!=|<=|>=|<|>)[[:space:]]*-?[0-9]{3,}\\b' " + src +
                       " --include='*.h#' | grep -vE 'const [A-Z_0-9]+:'",
                       "literal of 128+ in an if/while condition (mis-compiled by some H# 0.9 builds - use a const): ")
    n = n + Desktop.forbid("grep -rnE '^pub const ' " + src + " --include='*.h#'",
                           "`pub const` reads as 0 from another module in some H# 0.9 builds - use a pub fn: ")
    Desktop.ok(n, "no known H# pitfalls (big literals in conditions, cross-module pub const)")

    // 4a. `array_push(x, <if ... then ... else ...>)` evaluates to the wrong value in some H# 0.9 builds.
    n = Desktop.forbid("grep -rnE 'array_push\\(.*\\bthen\\b' " + src + " --include='*.h#'",
                       "if-expression inside array_push (bind it to a `let` first): ")
    Desktop.ok(n, "no if-expression inside array_push")

    // 4b. List_*_get returns a pointer BORROWED from its container; freeing it crashes the app.
    n = Desktop.forbid("grep -rnE '\\bMessage_free\\(' " + src + " --include='*.h#' | grep -v ';;'",
                       "Message_free on a message from List_Message_get (borrowed from the list - List_Message_free releases it): ")
    Desktop.ok(n, "no free of a pointer borrowed from a list")

    // 5. The app must not carry its own icon / index snapshot in git.
    var tracked = 0
    for (f in C.lines("git -C " + C.sq(Root) + " ls-files -- app/desktop/data/repository.json app/desktop/data/icon.png")) {
      if (f != "") {
        C.warning("generated file is tracked in git: %(f) (git rm --cached it; `bit` copies it at build time)")
        tracked = tracked + 1
      }
    }
    Desktop.ok(tracked, "no duplicated icon / index snapshot tracked in git")

    if (C.fileExists(Pack + "/bit-io-desktop.sh")) {
      if (C.run("sh -n " + C.sq(Pack + "/bit-io-desktop.sh"))) {
        Kit.say("  ok       packaging/bit-io-desktop.sh parses\n")
      } else {
        Desktop.bad("packaging/bit-io-desktop.sh has a syntax error")
      }
    }

    // 7. With a `bit` around, let it type-check the modules too.
    var bit = C.env("BIT_BIN") || (Kit.have("bit") ? "bit" : null)
    if (bit == null) {
      Kit.say("  skipped  `bit check` (bit is not installed)\n")
    } else if (C.run("cd " + C.sq(App) + " && " + C.sq(bit) + " check >/dev/null 2>&1")) {
      Kit.say("  ok       `bit check` passes\n")
    } else {
      Desktop.bad("`bit check` failed in app/desktop")
    }

    var v = Desktop.version()
    Kit.say("  version  %(v)\n")
    C.endgroup()

    if (__problems > 0) {
      C.summary("### Desktop app check\n\n:x: %(__problems) problem(s)")
      Host.exit(1)
    }
    C.summary("### Desktop app check\n\n:white_check_mark: layout OK - version `%(v)`")
    Kit.say("OK\n")
  }

  static printVersion() {
    var text = "name=%(Desktop.version())\n"
    Host.out(text)
    var gh = C.env("GITHUB_OUTPUT")
    if (gh != null) Host.append(gh, text)
  }

  // ── build ──────────────────────────────────────────────────────────────────

  static bitCommand() {
    var b = C.env("BIT_BIN") || (Kit.have("bit") ? "bit" : null)
    if (b == null) Kit.fail("`bit` not found (install it, or set BIT_BIN) - it builds the gui dependency and links it into the app")
    return b
  }

  static build() {
    Desktop.maybeSync()
    C.group("bit build --release (bit-io-desktop %(Desktop.version()))")
    // bit builds `gui` (HackerScript -> gui.hlib with the C-ABI facade; the first build takes a few
    // minutes) and then the H# program
    Kit.must("cd " + C.sq(App) + " && " + C.sq(Desktop.bitCommand()) + " build --release")
    C.endgroup()
    if (!C.fileExists(Binary)) Kit.fail("the build produced no " + Binary)
    Kit.say("  %(Binary)  (%(Kit.megabytes(Binary)))\n")
  }

  static ensureBinary() {
    if (!Opts["skipBuild"]) {
      Desktop.build()
    } else if (!C.fileExists(Binary)) {
      Kit.fail("--skip-build, but %(Binary) does not exist")
    }
  }

  // The gui library reaches the program as a shared object (the hlib C-ABI facade). `ldd` says where
  // the linker found it; it has to travel with the binary.
  static findFacade() {
    var found = []
    for (l in C.lines("ldd " + C.sq(Binary))) {
      var parts = l.split("=>")
      if (parts.count == 2) {
        var name = parts[0].trim()
        var where = parts[1].trim().split(" ")[0]
        var wanted = C.lower(name).contains("gui") || C.lower(where).contains("hlib-cache")
        if (name != "" && where.startsWith("/") && wanted) found.add(where)
      }
    }
    if (found.count == 0) {
      // not recorded by ldd (static, or looked up through the rpath): search the hlib cache
      for (l in C.lines("find \"$HOME/.hackeros\" -path '*hlib-cache*' -name '*gui*.so' 2>/dev/null | head -n 3")) {
        if (l != "") found.add(l)
      }
    }
    return found
  }

  // ── stage: the files of one installation ───────────────────────────────────
  //
  //   <root>/bin/bit-io-desktop                  launcher (sets LD_LIBRARY_PATH / BIT_IO_DATA)
  //   <root>/lib/bit-io/bit-io-desktop           the H# binary
  //   <root>/lib/bit-io/<gui facade>.so          the gui library
  //   <root>/share/bit-io/{repository.json,docs.md,icon.png}
  //   <root>/share/applications/bit-io-desktop.desktop
  //   <root>/share/icons/hicolor/256x256/apps/bit-io.png

  static put(root, source, dest, mode) {
    Kit.must("install -Dm%(mode) %(C.sq(source)) %(C.sq(root + "/" + dest))")
  }

  static stage(root, execPath) {
    Desktop.put(root, Pack + "/bit-io-desktop.sh", "bin/" + AppName, "755")
    Desktop.put(root, Binary, "lib/bit-io/" + AppName, "755")
    var facade = Desktop.findFacade()
    for (so in facade) Desktop.put(root, so, "lib/bit-io/" + C.basename(so), "755")
    Desktop.put(root, Data + "/docs.md", "share/bit-io/docs.md", "644")
    Desktop.put(root, Data + "/repository.json", "share/bit-io/repository.json", "644")
    Desktop.put(root, Data + "/icon.png", "share/bit-io/icon.png", "644")
    Desktop.put(root, Data + "/icon.png", "share/icons/hicolor/256x256/apps/bit-io.png", "644")
    var entry = Kit.read(Pack + "/bit-io-desktop.desktop") || ""
    if (execPath != null) entry = entry.replace("Exec=bit-io-desktop", "Exec=" + execPath)
    Kit.must("mkdir -p " + C.sq(root + "/share/applications"))
    C.writeFile(root + "/share/applications/bit-io-desktop.desktop", entry)
    if (facade.count == 0) {
      C.warning("no gui shared object found next to the binary (ldd lists none) - the package assumes it is linked in statically")
    }
  }

  // ── package ────────────────────────────────────────────────────────────────

  static package() {
    Desktop.maybeSync()
    Desktop.ensureBinary()
    var v = Desktop.version()
    var out = Kit.outDir(Opts["out"])
    var arch = Desktop.arch()
    var base = "%(AppName)-%(v)-linux-%(arch[0])"
    var work = Kit.abs("cache/desktop-pack")
    Kit.must("rm -rf " + C.sq(work) + " && mkdir -p " + C.sq(work))

    // tar.gz: a prefix tree (bin/ lib/ share/) that can be unpacked into /usr/local or ~/.local
    C.group("Package %(base).tar.gz")
    var tree = work + "/" + base
    Desktop.stage(tree, null)
    if (C.fileExists(License)) Kit.must("cp " + C.sq(License) + " " + C.sq(tree + "/LICENSE"))
    C.writeFile(tree + "/README.txt", [
      "bit.io Desktop %(v)",
      "",
      "Copy the three folders into a prefix and run bin/bit-io-desktop:",
      "  sudo cp -r bin lib share /usr/local/        (or  cp -r bin lib share ~/.local/)",
      "",
      "Needs: curl and a Wayland or X11 session.",
      "Optional: wl-clipboard or xclip (copy buttons), xdg-utils (opening links).",
      ""
    ].join("\n"))
    var tarball = out + "/" + base + ".tar.gz"
    Kit.must("tar -C " + C.sq(work) + " -czf " + C.sq(tarball) + " " + C.sq(base))
    Kit.checksum(tarball)
    C.endgroup()

    // .deb
    var deb = null
    if (Kit.have("dpkg-deb")) {
      C.group("Package %(base).deb")
      var root = work + "/deb"
      Desktop.stage(root + "/usr", "bit-io-desktop")
      Kit.must("mkdir -p " + C.sq(root + "/DEBIAN"))
      var kb = Num.fromString(C.capture("du -sk " + C.sq(root + "/usr") + " | cut -f1")) || 0
      C.writeFile(root + "/DEBIAN/control", [
        "Package: %(AppName)",
        "Version: %(v)",
        "Section: devel",
        "Priority: optional",
        "Architecture: %(arch[1])",
        "Installed-Size: %(kb)",
        "Depends: libc6, curl, xdg-utils",
        "Recommends: wl-clipboard | xclip",
        "Maintainer: HackerOS Team <hackeros068@gmail.com>",
        "Homepage: https://github.com/HackerOS-Linux-System/bit",
        "Description: bit.io package browser for the HackerOS desktop",
        " Browse the bit package index (H#, Hacker Lang, HackerScript libraries): READMEs, manifests,",
        " source files, releases and GitHub stats, with an offline cache. Written in H#; the interface",
        " is the gui library (HackerScript) used through hlib.",
        ""
      ].join("\n"))
      deb = out + "/" + base + ".deb"
      Kit.must("dpkg-deb --build --root-owner-group " + C.sq(root) + " " + C.sq(deb) + " >/dev/null")
      Kit.must("dpkg-deb --info " + C.sq(deb) + " | head -n 12")
      Kit.checksum(deb)
      C.endgroup()
    } else {
      C.warning("dpkg-deb not found - skipping the .deb")
    }

    var rows = "| `%(base).tar.gz` | %(Kit.megabytes(tarball)) |"
    if (deb != null) rows = rows + "\n| `%(base).deb` | %(Kit.megabytes(deb)) |"
    C.summary("### Desktop build\n\nVersion `%(v)` (%(arch[0]))\n\n| File | Size |\n| --- | --- |\n" + rows)
  }

  // ── smoke ──────────────────────────────────────────────────────────────────

  // The app has to start, open its window (headless backend) and keep running until the timeout.
  static smoke() {
    if (!C.fileExists(Binary)) Kit.fail("no binary - run `build` first (%(Binary))")
    C.group("Headless start")
    var home = Kit.abs("cache/smoke-home")
    var binary = Kit.abs(Binary)
    Kit.must("rm -rf " + C.sq(home) + " && mkdir -p " + C.sq(home))
    var facade = Desktop.findFacade()
    var libdir = facade.count > 0 ? "LD_LIBRARY_PATH=" + C.sq(C.dirname(facade[0])) + " " : ""
    var cmd = "cd %(C.sq(App)) && HOME=%(C.sq(home)) BIT_IO_DATA=%(C.sq(Kit.abs(Data))) GUI_BACKEND=headless %(libdir)timeout 6 %(C.sq(binary))"
    Kit.say("$ %(cmd)\n")
    var code = C.status(cmd)
    // 124 = still running when `timeout` stopped it: the success case for a GUI program
    if (code != 0 && code != 124) Kit.fail("the app exited early with code %(code)")
    Kit.say("  ok       the app stayed up for 6 seconds\n")
    C.endgroup()
  }

  // ── install / uninstall ────────────────────────────────────────────────────

  static install() {
    Desktop.maybeSync()
    Desktop.ensureBinary()
    var prefix = Kit.abs(Desktop.expandHome(Opts["prefix"]))
    C.group("Install into " + prefix)
    Desktop.stage(prefix, prefix + "/bin/" + AppName)
    if (Kit.have("update-desktop-database")) {
      C.run("update-desktop-database " + C.sq(prefix + "/share/applications") + " >/dev/null 2>&1")
    }
    if (Kit.have("gtk-update-icon-cache")) {
      C.run("gtk-update-icon-cache -q " + C.sq(prefix + "/share/icons/hicolor") + " >/dev/null 2>&1")
    }
    C.endgroup()
    Kit.say("Installed. Start it with `%(prefix)/bin/%(AppName)` or from the application menu.\n")
  }

  static uninstall() {
    var prefix = Kit.abs(Desktop.expandHome(Opts["prefix"]))
    C.group("Remove from " + prefix)
    for (rel in ["bin/" + AppName, "lib/bit-io", "share/bit-io",
                 "share/applications/bit-io-desktop.desktop", "share/icons/hicolor/256x256/apps/bit-io.png"]) {
      Kit.must("rm -rf " + C.sq(prefix + "/" + rel))
    }
    C.endgroup()
  }

  static usage() {
    System.print("""
usage: build-desktop-app.wren <command> [options]

commands:
  check               layout + rule checks (gui only through hlib, versions, known H# pitfalls)
  sync                copy index/repository.json + images/icon.png into app/desktop/data
  version             print the version that would be built
  build               sync + `bit build --release` in app/desktop
  package             build + tar.gz and .deb in dist/desktop
  smoke               start the built app headless for a few seconds
  install             install the release build into --prefix (default /usr/local)
  uninstall           remove it again

options:
  --out DIR           output directory (default: dist/desktop)
  --prefix DIR        install prefix (default: /usr/local; ~/.local for a per-user install)
  --skip-build        package / install the binary that is already built
  --no-sync           skip copying the index snapshot and the icon
  --quiet             print only errors
""")
  }
}

var Command = Opts["command"]
if (Command == "check") {
  Desktop.check()
} else if (Command == "sync") {
  Desktop.sync()
} else if (Command == "version") {
  Desktop.printVersion()
} else if (Command == "build") {
  Desktop.build()
} else if (Command == "package") {
  Desktop.package()
} else if (Command == "smoke") {
  Desktop.smoke()
} else if (Command == "install") {
  Desktop.install()
} else if (Command == "uninstall") {
  Desktop.uninstall()
} else if (Command == "help") {
  Desktop.usage()
} else {
  if (Command != null) Host.err("unknown command: %(Command)\n")
  Desktop.usage()
  Host.exit(2)
}
