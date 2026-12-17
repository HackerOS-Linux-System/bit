import "host" for Host
import "common" for C

var Opts = {
  "base": C.env("BASE_SHA", ""),
  "packages": C.splitCsv(C.env("PACKAGES")),
  "all": true,
  "index": C.env("INDEX_FILE", "index/repository.json"),
  "work": C.env("WORK_DIR", C.env("RUNNER_TEMP", "/tmp") + "/bit-test-package"),
  "strict": C.env("STRICT") == "1"
}

var Args = Host.args
var I = 0
while (I < Args.count) {
  var a = Args[I]
  var next = I + 1 < Args.count ? Args[I + 1] : null
  if (a == "--all") {
    Opts["all"] = true
  } else if (a == "--changed") {
    Opts["all"] = false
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
    System.print("usage: test-package.wren [--all | --changed | --packages a,b] [--base <git-ref>] [--index file] [--strict]")
    Host.exit(0)
  } else {
    Host.err("unknown option: %(a)\n")
    Host.exit(2)
  }
  I = I + 1
}
if (Opts["packages"].count > 0) Opts["all"] = false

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
System.print("bit CI: testing %(Candidates.count) package(s) (%(Picked[1]))")
if (Candidates.count == 0) {
  C.summary("### test-package\nNothing to test.")
  Host.exit(0)
}

var Bit = C.bitBin()
// an unreachable repository is only a hard failure when the package was asked for by name
var SkipUnreachable = Opts["all"] && !Opts["strict"]

C.run("rm -rf " + C.sq(Opts["work"]))
C.run("mkdir -p " + C.sq(Opts["work"]))

class Test {
  // Runs one bit sub-command inside the package; returns true on success.
  static bitIn(dir, env, args) { C.run("cd " + C.sq(dir) + " && " + env + C.sq(Bit) + " " + args) }

  static hasTestCommand(dir, env) {
    var out = C.capture("cd " + C.sq(dir) + " && " + env + C.sq(Bit) + " commands")
    return out.split("\n").any {|line|
      var l = line.trim()
      return l == "test" || l.startsWith("test ") || l.startsWith("test\t")
    }
  }

  // returns [status ("ok" | "warn" | "skip" | "fail"), detail, steps]
  static one(e) {
    var name = e["name"]
    if (!Test.nameOk(name)) return ["fail", "invalid name", ""]
    if (!e["target"].startsWith("https://")) return ["fail", "target is not an https:// URL", ""]

    var dir = Opts["work"] + "/src/" + name
    var got = C.fetch(e, dir)
    if (!got[0]) {
      if (SkipUnreachable) return ["skip", "repository not reachable: " + e["target"], ""]
      return ["fail", got[2], ""]
    }

    var sum = C.dirChecksum(dir)
    if (e["checksum"] != "" && e["checksum"].replace("sha256:", "") != sum) {
      return ["fail", "checksum pinned in the index does not match the source", "clone"]
    }

    var manifest = C.manifestOf(dir)
    if (manifest[0] == null) return ["fail", "no Bit.hk in the repository", "clone"]
    if (manifest[1]) {
      var msg = manifest[0] + " is a legacy manifest — migrate to Bit.hk"
      return [Opts["strict"] ? "fail" : "warn", msg, "clone"]
    }

    var offenders = C.capture("grep -rIl --include='*.h#' 'extern dynamic' " + C.sq(dir) +
                              " 2>/dev/null | grep -v '/.git/' | head -3")
    if (offenders != "") {
      return ["fail", "uses `extern dynamic` (bit links statically): " + offenders.replace("\n", ", "), "clone"]
    }

    var env = C.bitEnv(Opts["work"] + "/env/" + name, Opts["index"])
    if (!Test.bitIn(dir, env, "check")) return ["fail", "`bit check` failed", "clone"]
    if (!Test.bitIn(dir, env, "build")) return ["fail", "`bit build` failed", "clone, check"]
    if (Test.hasTestCommand(dir, env)) {
      if (!Test.bitIn(dir, env, "test")) return ["fail", "`bit test` failed", "clone, check, build"]
      return ["ok", "check, build and test passed", "clone, check, build, test"]
    }
    return ["ok", "check and build passed (no test command in Bit.hk)", "clone, check, build"]
  }

  // ^[A-Za-z0-9][A-Za-z0-9._-]*$, at most 64 bytes
  static nameOk(n) {
    var b = n.bytes
    return b.count > 0 && b.count <= 64 && C.isAlnum(b[0]) && b.all {|c| C.isAlnum(c) || c == 46 || c == 95 || c == 45 }
  }
}

var Marks = {"ok": "✅", "warn": "⚠️", "skip": "⏭️", "fail": "❌"}
var Count = {"ok": 0, "warn": 0, "skip": 0, "fail": 0}
var Rows = []
for (e in Candidates) {
  C.group("test " + e["name"])
  var r = Test.one(e)
  C.endgroup()

  var status = r[0]
  var detail = r[1]
  var pad = " " * (24 - e["name"].bytes.count).max(0)
  System.print("%(Marks[status])  %(e["name"])%(pad) %(detail)")
  Count[status] = Count[status] + 1
  if (status == "fail") C.error("%(e["name"]): %(detail)")
  if (status == "warn") C.warning("%(e["name"]): %(detail)")
  Rows.add("| %(Marks[status]) | `%(e["name"])` | %(detail) | %(r[2]) |")
}

C.summary("### test-package\n\n| | package | result | steps run |\n|---|---|---|---|\n" + Rows.join("\n") +
          "\n\n%(Count["ok"]) passed, %(Count["warn"]) warning(s), %(Count["skip"]) skipped, %(Count["fail"]) failed.")

if (Count["fail"] > 0) {
  System.print("\n%(Count["fail"]) package(s) failed")
  Host.exit(1)
}
System.print("\nno failures")
