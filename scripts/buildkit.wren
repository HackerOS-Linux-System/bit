import "host" for Host
import "common" for C

class Kit {
  static quiet=(value) { __quiet = value }

  static say(s) {
    if (__quiet != true) Host.out(s)
  }

  static fail(msg) {
    C.error(msg)
    Host.err("error: %(msg)\n")
    Host.exit(1)
  }

  // Runs a command; a failure ends the script.
  static must(cmd) { Kit.must(cmd, cmd) }
  static must(cmd, what) {
    Kit.say("$ %(cmd)\n")
    var code = C.status(cmd)
    if (code != 0) Kit.fail("%(what) failed (exit %(code))")
  }

  // Like must(), but the (very chatty) output goes to a log file; the tail is printed.
  static mustLogged(cmd, log, what) {
    Kit.say("$ %(cmd)\n")
    var code = C.status(cmd + " > " + C.sq(log) + " 2>&1")
    System.print(C.capture("tail -n %(code == 0 ? 15 : 80) " + C.sq(log)))
    if (code != 0) Kit.fail("%(what) failed (exit %(code)) - full log: %(log)")
  }

  static have(tool) { C.capture2("command -v " + C.sq(tool))[1] }
  static read(path) { Host.read(path) }

  static abs(p) { p.startsWith("/") ? p : C.capture("pwd") + "/" + p }

  static outDir(out) {
    var d = Kit.abs(out)
    Kit.must("mkdir -p " + C.sq(d))
    return d
  }

  static sha256(file) {
    var tool = Kit.have("sha256sum") ? "sha256sum " : "shasum -a 256 "
    return C.capture(tool + C.sq(file) + " | cut -d' ' -f1")
  }

  // Writes <artifact>.sha256 next to the artifact and prints the digest.
  static checksum(file) {
    var sum = Kit.sha256(file)
    var name = C.basename(file)
    C.writeFile(file + ".sha256", "%(sum)  %(name)\n")
    Kit.say("  %(sum)  %(name)\n")
    return sum
  }

  static megabytes(file) { C.megabytes(Host.size(file)) }
}
