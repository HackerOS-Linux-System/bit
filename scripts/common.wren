import "host" for Host

class C {
  // ── text ───────────────────────────────────────────────────────────────────

  // part of a string from byte `from` up to (not including) byte `to`
  static sub(s, from, to) {
    var n = s.bytes.count
    if (to > n) to = n
    if (from >= to) return ""
    return s[from...to]
  }
  static sub(s, from) { C.sub(s, from, s.bytes.count) }

  static lower(s) {
    var out = []
    for (b in s.bytes) out.add(String.fromByte(b >= 65 && b <= 90 ? b + 32 : b))
    return out.join("")
  }

  static isDigit(b) { b >= 48 && b <= 57 }
  static isAlnum(b) { C.isDigit(b) || (b >= 65 && b <= 90) || (b >= 97 && b <= 122) }
  static isHex(s) {
    if (s == "") return false
    for (b in s.bytes) {
      if (!(C.isDigit(b) || (b >= 65 && b <= 70) || (b >= 97 && b <= 102))) return false
    }
    return true
  }

  static basename(p) { p.split("/")[-1] }
  static dirname(p) {
    var parts = p.split("/")
    parts.removeAt(-1)
    return parts.join("/")
  }

  // [package] style lines: `-> key => value` gives [key, value], anything else null
  static entry(line) {
    var l = line.trim()
    if (!l.startsWith("->")) return null
    var at = l.indexOf("=>")
    if (at < 0) return null
    return [C.sub(l, 2, at).trim(), C.sub(l, at + 2).trim()]
  }

  // value of `key` in the [package] section of a Bit.hk, or null
  static manifestValue(text, key) {
    var inPackage = false
    for (line in text.split("\n")) {
      var l = line.trim()
      if (l.startsWith("[") && l.endsWith("]")) {
        inPackage = C.lower(C.sub(l, 1, l.bytes.count - 1)) == "package"
      } else if (inPackage) {
        var e = C.entry(l)
        if (e != null && e[0] == key) return e[1]
      }
    }
    return null
  }

  // 1048576 bytes -> "1.0 MB"
  static megabytes(bytes) {
    var tenths = (bytes / 1048576 * 10).round
    return "%((tenths / 10).floor).%(tenths % 10) MB"
  }

  static splitCsv(s) {
    if (s == null) return []
    var flat = s.replace("\n", ",").replace("\t", ",").replace("\r", ",").replace(" ", ",")
    return flat.split(",").where {|p| p != "" }.toList
  }

  // ── shell ──────────────────────────────────────────────────────────────────

  static sq(s) { "'" + "%(s)".replace("'", "'\\''") + "'" }

  // exit status of a command
  static status(cmd) { Host.run(cmd) }
  static run(cmd) { Host.run(cmd) == 0 }

  // [trimmed stdout, success]
  static capture2(cmd) {
    var r = Host.capture(cmd + " 2>/dev/null")
    return [r[1].trim(), r[0] == 0]
  }
  static capture(cmd) { C.capture2(cmd)[0] }

  static lines(cmd) {
    var out = Host.capture(cmd + " 2>/dev/null")[1].split("\n")
    if (out.count > 0 && out[-1] == "") out.removeAt(-1)
    return out
  }

  static fileExists(path) { Host.exists(path) }
  static scriptDir { Host.scriptDir }

  // environment variable; unset and empty are both null
  static env(name) {
    var v = Host.env(name)
    return v == "" ? null : v
  }
  static env(name, fallback) { C.env(name) || fallback }

  static writeFile(path, content) {
    if (!Host.write(path, content)) Fiber.abort("cannot write %(path)")
  }

  // The index is not part of this repository: download it when it is missing.
  static ensureIndex(file) {
    if (C.fileExists(file) || !file.endsWith("index/repository.json")) return
    C.run("bash " + C.sq(C.scriptDir + "/fetch-index.sh") + " " + C.sq(file))
  }

  // ── CI output ──────────────────────────────────────────────────────────────

  static group(title) { System.print("::group::%(title)") }
  static endgroup() { System.print("::endgroup::") }
  static error(msg) { System.print("::error::%(msg)") }
  static warning(msg) { System.print("::warning::%(msg)") }

  static summary(text) {
    var path = C.env("GITHUB_STEP_SUMMARY")
    if (path != null) Host.append(path, text + "\n")
  }

  // ── the library index (parsed with jq) ─────────────────────────────────────

  // Returns a list of maps: name, target, lang, rev, checksum, dir, kind, raw (compact json).
  // `source` is {"file": path} or {"cmd": shell command producing the JSON}.
  static readIndex(source) {
    var filter = """
jq -r '.libraries[] | [.name, (.target // .url // .git // ""), (.lang // ""), (.rev // ""), (.checksum // ""), (.dir // .subdir // .directory // .file // .path // ""), (.type // .kind // ""), tojson] | @tsv'
"""
    var cmd = source.containsKey("file") ? filter + " " + C.sq(source["file"]) : source["cmd"] + " | " + filter
    var keys = ["name", "target", "lang", "rev", "checksum", "dir", "kind"]
    var list = []
    for (l in C.lines(cmd)) {
      var f = l.split("\t")
      if (f.count >= 8) {
        var e = {}
        for (i in 0...7) e[keys[i]] = f[i]
        e["raw"] = f[7..-1].join("\t")
        list.add(e)
      }
    }
    return list
  }

  static indexByName(list) {
    var t = {}
    for (e in list) t[C.lower(e["name"])] = e
    return t
  }

  // ── where a package comes from (mirror of bit's src/locator.h#) ────────────
  //
  // An entry's `target` is a git repository, ONE DIRECTORY of one (`.../tree/<ref>/<dir>`, `url#dir`,
  // the `dir` key), ONE FILE of one (`.../blob/<ref>/<file>`, the `file` key) or a file that is
  // downloaded as it is (raw.githubusercontent.com, any https url that ends in a source file,
  // `"type": "file"`). Returns {"kind": "git" | "http", "url":, "rev":, "dir":}.

  static isFileName(name) {
    var low = C.lower(name)
    var exts = [".h#", ".hl", ".hcs", ".hlib", ".hk", ".h", ".c", ".rs", ".lua", ".sh", ".md", ".txt", ".json", ".toml"]
    return exts.any {|x| low.endsWith(x) }
  }

  static segments(path) { path.split("/").where {|s| s != "" }.toList }
  static join(segs, from, stop) {
    var out = []
    var i = from
    while (i < stop) {
      out.add(segs[i])
      i = i + 1
    }
    return out.join("/")
  }
  static decode(s) { s.replace("\%23", "#").replace("\%20", " ") }
  static noScheme(url) {
    if (url.startsWith("https://")) return C.sub(url, 8)
    if (url.startsWith("http://")) return C.sub(url, 7)
    return url
  }
  static noQuery(url) {
    var at = url.indexOf("?")
    return at < 0 ? url : C.sub(url, 0, at)
  }

  // a branch called main / master / HEAD in a url means "the default branch": no rev
  static branchValue(b) { (b == "main" || b == "master" || b == "HEAD") ? "" : b }

  static found(segs, repoEnd, branchAt, pathFrom) {
    return {
      "kind": "git",
      "url": "https://" + C.join(segs, 0, repoEnd),
      "rev": C.branchValue(C.decode(segs[branchAt])),
      "dir": C.decode(C.join(segs, pathFrom, segs.count))
    }
  }

  // indices are 0-based: segs[0] is the host
  static forgeParse(base) {
    var segs = C.segments(C.noQuery(C.noScheme(base)))
    var n = segs.count
    if (n < 5) return null
    var host = C.lower(segs[0])
    var refWords = ["tree", "blob", "raw"]
    // GitLab: group/sub/repo/-/tree|blob|raw/<ref>/<path>
    var i = 2
    while (i <= n - 3) {
      if (segs[i] == "-" && refWords.contains(segs[i + 1])) return C.found(segs, i, i + 2, i + 3)
      i = i + 1
    }
    var j = 3
    while (j <= n - 2) {
      var s = segs[j]
      var nx = segs[j + 1]
      // Codeberg / Gitea / Forgejo: src|raw/branch|tag|commit/<ref>/<path>
      if ((s == "src" || s == "raw") && (nx == "branch" || nx == "tag" || nx == "commit") && j + 2 < n) {
        return C.found(segs, j, j + 2, j + 3)
      }
      // GitHub (and Gitea): tree|blob|raw/<ref>/<path>
      if (refWords.contains(s)) return C.found(segs, j, j + 1, j + 2)
      // Bitbucket: src/<ref>/<path>
      if (s == "src" && host.contains("bitbucket")) return C.found(segs, j, j + 1, j + 2)
      j = j + 1
    }
    return null
  }

  static resolveTarget(e) {
    var t = C.decode(e["target"] || "")
    var base = t
    var frag = ""
    var h = t.indexOf("#")
    if (h >= 0) {
      base = C.sub(t, 0, h)
      frag = C.sub(t, h + 1)
      if (frag == "" && base.endsWith(".h")) base = base + "#"   // `lib.h#` is a file name
    }
    var rest = C.noQuery(C.noScheme(base))
    var parts = C.segments(rest)
    var host = parts.count > 0 ? C.lower(parts[0]) : ""
    var last = parts.count > 0 ? parts[-1] : ""
    var web = base.startsWith("https://") || base.startsWith("http://")

    var r
    if (host == "raw.githubusercontent.com" || host == "gist.githubusercontent.com") {
      r = {"kind": "http", "url": base, "rev": "", "dir": ""}
    } else {
      r = C.forgeParse(base)
      if (r != null) {
        if (r["dir"] == "") r["dir"] = frag
      } else if (web && C.isFileName(last)) {
        r = {"kind": "http", "url": base, "rev": "", "dir": ""}
      } else {
        r = {"kind": "git", "url": base, "rev": "", "dir": frag}
      }
    }

    // the explicit keys of the entry win over what the url says
    if (["file", "http", "url", "download"].contains(e["kind"])) r = {"kind": "http", "url": r["url"], "rev": "", "dir": ""}
    if (r["kind"] == "git" && (e["dir"] || "") != "") r["dir"] = e["dir"]
    if ((e["rev"] || "") != "") r["rev"] = e["rev"]
    if (r["kind"] != "git") r["dir"] = ""
    return r
  }

  // ── fetching a package ─────────────────────────────────────────────────────

  // Clones `url` (optionally at `rev`, a branch/tag/commit) into `dest`.
  static clone(url, rev, dest) {
    C.run("rm -rf " + C.sq(dest))
    var base = "git clone --quiet "
    if (rev == "") {
      for (attempt in 1..3) {
        if (C.run(base + "--depth=1 " + C.sq(url) + " " + C.sq(dest))) return true
        C.run("sleep 3")
      }
      return false
    }
    if (C.run(base + "--depth=1 --branch " + C.sq(rev) + " " + C.sq(url) + " " + C.sq(dest) + " 2>/dev/null")) return true
    C.run("rm -rf " + C.sq(dest))
    return C.run(base + C.sq(url) + " " + C.sq(dest)) &&
           C.run("git -C " + C.sq(dest) + " checkout --quiet " + C.sq(rev))
  }

  // Clones only `part` (a directory or a file) of a repository: sparse + blob-less, so a monorepo is
  // not fetched whole. Falls back to the ordinary clone (same result, the caller picks `part` out).
  static cloneSub(url, rev, dest, part) {
    C.run("rm -rf " + C.sq(dest))
    var br = rev != "" ? "--branch " + C.sq(rev) + " " : ""
    var cmd = "( git clone --quiet --depth=1 --filter=blob:none --sparse " + br + C.sq(url) + " " + C.sq(dest) +
              " && git -C " + C.sq(dest) + " sparse-checkout set --no-cone " + C.sq("/" + part) + " ) 2>/dev/null"
    if (C.run(cmd)) return true
    return C.clone(url, rev, dest)
  }

  static langOfFile(fname) {
    var low = C.lower(fname)
    if (low.endsWith(".h#")) return "h#"
    if (low.endsWith(".hl")) return "hl"
    if (low.endsWith(".hcs")) return "hs"
    return null
  }

  // A lone file becomes a tiny library (same as bit): a directory with the file and, for H# / Hacker
  // Lang / HackerScript sources, a generated Bit.hk naming it as the library entry.
  static wrapFile(path, name, out) {
    var fname = C.basename(path)
    C.run("rm -rf " + C.sq(out) + " && mkdir -p " + C.sq(out))
    if (!C.run("cp -f " + C.sq(path) + " " + C.sq(out + "/" + fname))) return false
    var lang = C.langOfFile(fname)
    if (lang == null) return true
    return Host.write(out + "/Bit.hk", "[package]\n-> name => %(name)\n-> version => 0.0.0\n-> lang => %(lang)" +
                      "\n\n[layout]\n-> lib-entry => %(fname)\n")
  }

  // Fetches an index entry into `dest` the way `bit install` does: the whole repository, ONE DIRECTORY
  // of it, ONE FILE of it, or a downloaded file. Returns [ok, commit-or-content-id, error message].
  static fetch(e, dest) {
    var r = C.resolveTarget(e)
    var url = r["url"]
    var rev = r["rev"]
    var dir = r["dir"]
    var stage = dest + ".stage"
    C.run("rm -rf " + C.sq(dest) + " " + C.sq(stage))
    var cannot = "cannot clone " + url + (rev != "" ? " @ " + rev : "")

    if (r["kind"] == "http") {
      C.run("mkdir -p " + C.sq(stage))
      var fname = C.noQuery(url)
      fname = fname.endsWith("/") ? "" : C.decode(C.basename(fname))
      if (fname == "") return [false, "", "the url names no file: " + url]
      var file = stage + "/" + fname
      if (!C.run("curl -fsSL --retry 3 --connect-timeout 15 " + C.sq(url.replace("#", "\%23")) + " -o " + C.sq(file))) {
        return [false, "", "cannot download " + url]
      }
      var id = C.sub(C.dirChecksum(stage), 0, 40)
      if (!C.wrapFile(file, e["name"], dest)) return [false, "", "cannot prepare " + fname]
      C.run("rm -rf " + C.sq(stage))
      return [true, id, ""]
    }

    if (dir == "") {
      if (!C.clone(url, rev, dest)) return [false, "", cannot]
      return [true, C.commitOf(dest), ""]
    }

    if (!C.cloneSub(url, rev, stage, dir)) return [false, "", cannot]
    var commit = C.commitOf(stage)
    var held = stage + "/" + dir
    var ok
    if (C.capture("test -d " + C.sq(held) + " && echo dir") == "dir") {
      ok = C.run("mv " + C.sq(held) + " " + C.sq(dest))
    } else if (C.capture("test -f " + C.sq(held) + " && echo file") == "file") {
      ok = C.wrapFile(held, e["name"], dest)
    } else {
      C.run("rm -rf " + C.sq(stage))
      return [false, commit, "the repository has no directory or file '%(dir)'"]
    }
    C.run("rm -rf " + C.sq(stage))
    if (!ok) return [false, commit, "cannot place " + dir]
    return [true, commit, ""]
  }

  static commitOf(dir) { C.capture("git -C " + C.sq(dir) + " rev-parse HEAD") }

  // Same algorithm as bit's src/checksum.h# (`dir_checksum`): sha256 over the
  // sorted per-file sha256 list, .git/ and .bit/ excluded.
  static dirChecksum(dir) {
    var cmd = "cd " + C.sq(dir) + " && find . -type f -not -path './.git/*' -not -path './.bit/*' -print0 " +
              "| LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -d' ' -f1"
    return C.capture(cmd)
  }

  // Which manifest does the package carry?  Returns [name or null, is legacy].
  static manifestOf(dir) {
    for (m in ["Bit.hk", "bit.hk"]) {
      if (C.fileExists(dir + "/" + m)) return [m, false]
    }
    for (m in ["Bytes.hk", "bytes.hk", "Virus.hk"]) {
      if (C.fileExists(dir + "/" + m)) return [m, true]
    }
    return [null, false]
  }

  // Environment that keeps a bit run hermetic and pointed at *this* index.
  static bitEnv(workdir, indexFile) {
    // bit runs after a `cd` into the package, so the path must be absolute
    if (!indexFile.startsWith("/")) indexFile = (C.env("PWD") || C.capture("pwd")) + "/" + indexFile
    return "BIT_HOME=" + C.sq(workdir + "/libs") + " BIT_DIR=" + C.sq(workdir + "/state") +
           " BIT_INDEX_FILE=" + C.sq(indexFile) + " NO_COLOR=1 "
  }

  static bitBin() { C.env("BIT_BIN", "bit") }

  // ── base-vs-head comparison of the index ───────────────────────────────────

  static isZeroSha(s) { s == null || s.replace("0", "") == "" }

  // Command that prints index/repository.json as it was at `ref`, null if unavailable.
  static indexAt(ref) {
    if (C.isZeroSha(ref)) return null
    var cmd = "git show " + C.sq(ref + ":index/repository.json")
    var r = C.capture2(cmd)
    return (!r[1] || r[0] == "") ? null : cmd
  }

  // Selects the entries a script should work on: opts "packages" (explicit names), "all",
  // "base" (git ref to diff against, falls back to HEAD~1) and "index" (path, already read
  // into `head`). Returns [list, human readable reason].
  static pickCandidates(opts, head) {
    if (opts["packages"].count > 0) {
      var by = C.indexByName(head)
      var out = []
      for (n in opts["packages"]) {
        var e = by[C.lower(n)]
        if (e == null) {
          C.error("'%(n)' is not in %(opts["index"])")
          Host.exit(2)
        }
        out.add(e)
      }
      return [out, "requested packages"]
    }
    if (opts["all"]) return [head, "whole index"]

    // an index that git does not track (it lives in the bit.io repository) has no earlier
    // revision here: nothing counts as changed, rather than everything
    if (C.capture("git ls-files -- " + C.sq(opts["index"])) == "") {
      return [[], "the index is maintained in bit.io - use --all or --packages"]
    }

    var baseRef = opts["base"]
    var baseCmd = C.indexAt(baseRef)
    if (baseCmd == null) {
      baseRef = "HEAD~1"
      baseCmd = C.indexAt(baseRef)
    }
    if (baseCmd == null) return [head, "no earlier revision to compare with - whole index"]

    var before = C.indexByName(C.readIndex({"cmd": baseCmd}))
    var out = head.where {|e|
      var old = before[C.lower(e["name"])]
      return old == null || old["raw"] != e["raw"]
    }.toList
    return [out, "new or changed since %(baseRef)"]
  }
}
