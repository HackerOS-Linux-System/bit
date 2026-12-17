import "host" for Host
import "common" for C

var Usage = "usage: validate-index.wren [--base <git-ref>] [--index file] [--strict] [--offline]"
var Opts = {
  "base": C.env("BASE_SHA", ""),
  "index": C.env("INDEX_FILE", "index/repository.json"),
  "strict": false,
  "offline": false
}

var Args = Host.args
var I = 0
while (I < Args.count) {
  var a = Args[I]
  if (a == "--base" || a == "--index") {
    I = I + 1
    var value = I < Args.count ? Args[I] : ""
    Opts[C.sub(a, 2)] = value
  } else if (a == "--strict") {
    Opts["strict"] = true
  } else if (a == "--offline") {
    Opts["offline"] = true
  } else if (a == "-h" || a == "--help") {
    System.print(Usage)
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

// the base revision: entries there are "existing"
var BaseCmd = C.indexAt(Opts["base"]) || C.indexAt("HEAD~1")
var Before = BaseCmd == null ? null : C.indexByName(C.readIndex({"cmd": BaseCmd}))

class Policy {
  static init() {
    __errors = 0
    __warnings = 0
    __rows = []
  }
  static errors { __errors }
  static warnings { __warnings }
  static rows { __rows }

  static fail(name, msg) {
    __errors = __errors + 1
    C.error("index: %(name): %(msg)")
    __rows.add("| ❌ | `%(name)` | %(msg) |")
  }
  static warn(name, msg) {
    __warnings = __warnings + 1
    C.warning("index: %(name): %(msg)")
    __rows.add("| ⚠️ | `%(name)` | %(msg) |")
  }

  static isTag(rev) {
    var s = (rev.startsWith("v") || rev.startsWith("V")) ? C.sub(rev, 1) : rev
    var parts = s.split(".")
    if (parts.count < 2 || parts[0] == "" || !parts[0].bytes.all {|b| C.isDigit(b) }) return false
    var rest = parts[1..-1].join(".")
    if (rest == "" || !C.isDigit(rest.bytes[0])) return false
    return rest.bytes.all {|b| C.isAlnum(b) || b == 46 || b == 45 || b == 43 }   // . - +
  }
  static isFullCommit(rev) { rev.bytes.count == 40 && C.isHex(rev) }

  static tagExists(url, tag) {
    var out = C.capture("GIT_TERMINAL_PROMPT=0 git ls-remote --tags --refs " + C.sq(url) + " " + C.sq("refs/tags/" + tag))
    return out != ""
  }
}
Policy.init()

for (e in Head) {
  var name = e["name"]
  var rev = e["rev"]
  var old = Before == null ? null : Before[C.lower(name)]
  // without a base revision there is nothing to compare with: legacy rules only
  var enforced = Before != null && (old == null || old["target"] != e["target"])

  if (e["checksum"] != "") {
    var sum = e["checksum"].startsWith("sha256:") ? C.sub(e["checksum"], 7) : e["checksum"]
    if (!(sum.bytes.count == 64 && C.isHex(sum))) Policy.fail(name, "`checksum` must be sha256:<64 hex characters>")
  }

  if (rev == "") {
    if (enforced) {
      Policy.fail(name, (old == null ? "new entry" : "changed target") +
                  " needs a pinned `rev` (a version tag such as v1.0.0, or a full commit id)")
    } else if (Opts["strict"]) {
      Policy.fail(name, "no pinned `rev` (--strict)")
    } else {
      Policy.warn(name, "no pinned `rev` (grandfathered — pin it when you next touch the entry)")
    }
  } else if (!(Policy.isTag(rev) || Policy.isFullCommit(rev))) {
    var msg = "`rev` = '%(rev)' is not a pin: use a version tag (v1.2.3) or a full 40-character commit id, not a branch"
    if (enforced || Opts["strict"]) {
      Policy.fail(name, msg)
    } else {
      Policy.warn(name, msg)
    }
  } else if (Policy.isTag(rev) && !Opts["offline"] && (enforced || Opts["strict"])) {
    var url = C.resolveTarget(e)["url"]      // `.../tree/<ref>/<dir>` entries: the repository itself
    if (!Policy.tagExists(url, rev)) Policy.fail(name, "tag '%(rev)' does not exist in %(url)")
  }
}

var Checked = Before != null ? "new/changed entries must be pinned" : "no base revision — legacy rules only"
System.print("index: %(Head.count) entries, %(Policy.errors) error(s), %(Policy.warnings) warning(s) (%(Checked))")
if (Policy.rows.count > 0) {
  C.summary("### index pin policy\n\n| | entry | problem |\n|---|---|---|\n" + Policy.rows.join("\n") +
            "\n\n%(Policy.errors) error(s), %(Policy.warnings) warning(s).")
}
Host.exit(Policy.errors > 0 ? 1 : 0)
