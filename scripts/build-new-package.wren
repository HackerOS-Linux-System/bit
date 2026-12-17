import "host" for Host
import "common" for C

var Opts = {
  "base": C.env("BASE_SHA", ""),
  "packages": C.splitCsv(C.env("PACKAGES")),
  "all": false,
  "index": C.env("INDEX_FILE", "index/repository.json"),
  "work": C.env("WORK_DIR", C.env("RUNNER_TEMP", "/tmp") + "/bit-build-new-package"),
  "strict": C.env("STRICT") == "1"
}

var Args = Host.args
var I = 0
while (I < Args.count) {
  var a = Args[I]
  var next = I + 1 < Args.count ? Args[I + 1] : null
  if (a == "--all") {
    Opts["all"] = true
  } else if (a == "--packages") {
    I = I + 1
    Opts["packages"] = C.splitCsv(next)
  } else if (a == "--base") {
    I = I + 1
    Opts["base"] = next || ""
  } else if (a == "--index") {
    I = I + 1
    Opts["index"] = next
  } else if (a == "--work-dir") {
    I = I + 1
    Opts["work"] = next
  } else if (a == "--strict") {
    Opts["strict"] = true
  } else if (a == "-h" || a == "--help") {
    System.print("usage: build-new-package.wren [--all | --packages a,b | --base <git-ref>] [--index file] [--strict]")
    Host.exit(0)
  } else {
    Host.err("unknown option: %(a)\n")
    Host.exit(2)
  }
  I = I + 1
}

C.ensureIndex(Opts["index"])
if (!C.fileExists(Opts["index"])) {
  C.error("index file not found: " + Opts["index"])
  Host.exit(2)
}

var Head = C.readIndex({"file": Opts["index"]})
if (Head.count == 0) {
  C.error(Opts["index"] + " has no libraries (or is not valid JSON)")
  Host.exit(2)
}

var Picked = C.pickCandidates(Opts, Head)
var Candidates = Picked[0]
System.print("bit CI: %(Candidates.count) package(s) to build (%(Picked[1]))")
if (Candidates.count == 0) {
  C.summary("### build-new-package\nNo library entry was added or changed — nothing to build.")
  Host.exit(0)
}

var Bit = C.bitBin()
C.run("rm -rf " + C.sq(Opts["work"]))
C.run("mkdir -p " + C.sq(Opts["work"]))

class Build {
  // ^[A-Za-z0-9][A-Za-z0-9._-]*$, at most 64 bytes
  static nameOk(n) {
    var b = n.bytes
    return b.count > 0 && b.count <= 64 && C.isAlnum(b[0]) && b.all {|c| C.isAlnum(c) || c == 46 || c == 95 || c == 45 }
  }

  // returns [status ("ok" | "warn" | "fail"), detail, commit, checksum]
  static one(e) {
    var name = e["name"]
    if (!Build.nameOk(name)) return ["fail", "invalid name", "", ""]
    if (!e["target"].startsWith("https://")) return ["fail", "target is not an https:// URL", "", ""]

    var dir = Opts["work"] + "/src/" + name
    C.run("mkdir -p " + C.sq(Opts["work"] + "/state/" + name))

    // the whole repository, one directory of it, one file of it, or a downloaded file (see common.wren)
    var got = C.fetch(e, dir)
    if (!got[0]) return ["fail", got[2], "", ""]
    var commit = got[1]
    var sum = C.dirChecksum(dir)

    if (e["checksum"] != "" && e["checksum"].replace("sha256:", "") != sum) {
      return ["fail", "checksum pinned in the index does not match the fetched source", commit, sum]
    }

    var manifest = C.manifestOf(dir)
    if (manifest[0] == null) return ["fail", "no Bit.hk in the repository (bit needs a manifest)", commit, sum]
    if (manifest[1]) {
      var msg = manifest[0] + " is a legacy manifest — add a Bit.hk (bit builds Bit.hk projects)"
      return [Opts["strict"] ? "fail" : "warn", msg, commit, sum]
    }

    // static-linking rule of bit: `extern dynamic` is not allowed in H# sources
    var offenders = C.capture("grep -rIl --include='*.h#' 'extern dynamic' " + C.sq(dir) +
                              " 2>/dev/null | grep -v '/.git/' | head -3")
    if (offenders != "") {
      return ["fail", "uses `extern dynamic` (bit links statically): " + offenders.replace("\n", ", "), commit, sum]
    }

    var env = C.bitEnv(Opts["work"] + "/env/" + name, Opts["index"])
    if (!C.run("cd " + C.sq(dir) + " && " + env + C.sq(Bit) + " build --release")) {
      return ["fail", "`bit build --release` failed", commit, sum]
    }

    var produced = C.capture("find " + C.sq(dir + "/cache/build/release") + " -maxdepth 1 -type f 2>/dev/null | head -1")
    if (produced == "") return ["fail", "build succeeded but cache/build/release is empty", commit, sum]
    return ["ok", "built", commit, sum]
  }
}

var Marks = {"ok": "✅", "warn": "⚠️", "fail": "❌"}
var Count = {"ok": 0, "warn": 0, "fail": 0}
var Rows = []
for (e in Candidates) {
  C.group("build " + e["name"])
  var r = Build.one(e)
  C.endgroup()

  var status = r[0]
  var detail = r[1]
  var sum = r[3] != "" ? "sha256:" + C.sub(r[3], 0, 16) + "…" : ""
  var pad = " " * (24 - e["name"].bytes.count).max(0)
  System.print("%(Marks[status])  %(e["name"])%(pad) %(detail)")
  Count[status] = Count[status] + 1
  if (status == "fail") C.error("%(e["name"]): %(detail)")
  if (status == "warn") C.warning("%(e["name"]): %(detail)")
  Rows.add("| %(Marks[status]) | `%(e["name"])` | %(detail) | `%(C.sub(r[2], 0, 12))` | `%(sum)` |")
}

C.summary("### build-new-package\n\n| | package | result | commit | checksum |\n|---|---|---|---|---|\n" +
          Rows.join("\n") +
          "\n\n%(Count["ok"]) built, %(Count["warn"]) warning(s), %(Count["fail"]) failed.")

if (Count["fail"] > 0) {
  System.print("\n%(Count["fail"]) package(s) failed")
  Host.exit(1)
}
System.print("\nall packages OK")
