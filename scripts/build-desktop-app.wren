import "host" for Host
import "common" for C
import "buildkit" for Kit

var Root = C.scriptDir + "/.."
var Android = Root + "/app/phones/android"
var Ios = Root + "/app/phones/ios"
var IndexFile = Root + "/index/repository.json"
var Icon = Root + "/images/icon.png"
var Mark = Root + "/images/mark.png" // the "b" alone: readable at icon size
var BundleId = "org.hackeros.bitio"

var Opts = {"command": null, "out": C.env("PHONE_OUT_DIR", "dist/phone"), "debug": false, "sync": true}

var Args = Host.args
var I = 0
while (I < Args.count) {
  var a = Args[I]
  if (a == "--out") {
    I = I + 1
    if (I < Args.count) Opts["out"] = Args[I]
  } else if (a == "--debug") {
    Opts["debug"] = true
  } else if (a == "--no-sync") {
    Opts["sync"] = false
  } else if (a == "--icons") {
    // accepted for backwards compatibility: icons are always copied now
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

var AppIconJson = """
{
  "images": [
    {
      "filename": "AppIcon-1024.png",
      "idiom": "universal",
      "platform": "ios",
      "size": "1024x1024"
    }
  ],
  "info": { "author": "xcode", "version": 1 }
}
"""

var AppLogoJson = """
{
  "images": [
    { "filename": "logo.png", "idiom": "universal", "scale": "1x" },
    { "idiom": "universal", "scale": "2x" },
    { "idiom": "universal", "scale": "3x" }
  ],
  "info": { "author": "xcode", "version": 1 }
}
"""

// shared inputs are at the end: images/ and index/ are copied into both apps at build time
var Required = [
  "app/phones/android/build.gradle.kts",
  "app/phones/android/settings.gradle.kts",
  "app/phones/android/src/main/AndroidManifest.xml",
  "app/phones/android/src/main/kotlin/org/hackeros/bitio/MainActivity.kt",
  "app/phones/android/src/main/kotlin/org/hackeros/bitio/BitApplication.kt",
  "app/phones/android/src/main/kotlin/org/hackeros/bitio/ui/BitApp.kt",
  "app/phones/android/src/main/res/values/themes.xml",
  "app/phones/ios/project.yml",
  "app/phones/ios/BitIO/BitIOApp.swift",
  "app/phones/ios/BitIO/Views/RootView.swift",
  "app/phones/ios/BitIO/Assets.xcassets/Contents.json",
  "index/repository.json",
  "images/icon.png",
  "images/mark.png"
]

class Phone {
  // ── version ────────────────────────────────────────────────────────────────

  // `[package] version => x.y.z` of the root Bit.hk (the phone apps follow bit's own version)
  static bitVersion() {
    var v = C.manifestValue(Kit.read(Root + "/Bit.hk") || "", "version")
    if (v == null) return "0.5.0"
    var out = []
    for (b in v.bytes) {
      if (!(C.isAlnum(b) || b == 46 || b == 45 || b == 43)) break
      out.add(String.fromByte(b))
    }
    return out.count > 0 ? out.join("") : "0.5.0"
  }

  // leading `n` dotted numbers of a version, or null
  static numeric(name, n) {
    var parts = name.split(".")
    if (parts.count < n) return null
    var out = []
    for (i in 0...n) {
      var digits = ""
      for (b in parts[i].bytes) {
        if (!C.isDigit(b)) break
        digits = digits + String.fromByte(b)
      }
      // every part but the last must be digits only
      if (digits == "" || (i < n - 1 && digits != parts[i])) return null
      out.add(digits)
    }
    return out.join(".")
  }

  static version() {
    var name = C.env("BIT_VERSION_NAME") || Phone.bitVersion()
    var code = Num.fromString(C.env("BIT_VERSION_CODE", "x"))
    if (code == null) code = Num.fromString(C.env("GITHUB_RUN_NUMBER", "x"))
    if (code == null) code = Num.fromString(C.capture("git -C " + C.sq(Root) + " rev-list --count HEAD"))
    if (code == null) code = 1
    // store-friendly: marketing version must be dotted numerics for iOS
    var iosName = Phone.numeric(name, 3) || Phone.numeric(name, 2) || "0.5.0"
    return {"name": name, "code": code.floor, "iosName": iosName}
  }

  // ── sync: index snapshot + icons (generated at build time, never committed) ─

  static syncSeed(platform) {
    C.ensureIndex(IndexFile)
    if (!C.fileExists(IndexFile)) Kit.fail("missing " + IndexFile)
    // the apps tolerate trailing commas, but warn so the index gets fixed
    if (!C.run("jq -e '.libraries | type == \"array\" and length > 0' " + C.sq(IndexFile) + " >/dev/null 2>&1")) {
      C.warning("index/repository.json is not strict JSON - the apps still parse it, but fix the file")
    }
    var seed = platform == "android" ? "/src/main/assets/repository.json" : "/BitIO/Resources/repository.json"
    var dest = (platform == "android" ? Android : Ios) + seed
    Kit.must("mkdir -p " + C.sq(C.dirname(dest)))
    Kit.must("cp " + C.sq(IndexFile) + " " + C.sq(dest))
  }

  // Android: plain copies of images/mark.png (no resizing, no tools needed).
  static syncIconsAndroid() {
    if (!C.fileExists(Mark)) Kit.fail("missing " + Mark)
    for (rel in ["mipmap-xxxhdpi/ic_launcher.png", "drawable-nodpi/bit_icon.png"]) {
      var dest = Android + "/src/main/res/" + rel
      Kit.must("mkdir -p " + C.sq(C.dirname(dest)))
      Kit.must("cp " + C.sq(Mark) + " " + C.sq(dest))
    }
  }

  // iOS: the in-app logo is a plain copy; the 1024x1024 app icon must be opaque, so it is
  // scaled up and flattened on white (ImageMagick, or sips on a Mac without it).
  static syncIconsIos() {
    if (!C.fileExists(Mark)) Kit.fail("missing " + Mark)
    var assets = Ios + "/BitIO/Assets.xcassets"
    var appicon = assets + "/AppIcon.appiconset"
    var applogo = assets + "/AppLogo.imageset"
    Kit.must("mkdir -p " + C.sq(appicon) + " " + C.sq(applogo))

    Kit.must("cp " + C.sq(Mark) + " " + C.sq(applogo + "/logo.png"))
    C.writeFile(applogo + "/Contents.json", AppLogoJson + "\n")
    C.writeFile(appicon + "/Contents.json", AppIconJson + "\n")

    var dest = appicon + "/AppIcon-1024.png"
    var tool = Kit.have("magick") ? "magick" : (Kit.have("convert") ? "convert" : null)
    if (tool != null) {
      Kit.must("%(tool) %(C.sq(Mark)) -resize 1024x1024 -background white -alpha remove -alpha off %(C.sq(dest))")
    } else if (Kit.have("sips")) {
      C.warning("ImageMagick not found - scaling the icon with sips (the app icon keeps its alpha channel)")
      Kit.must("sips -z 1024 1024 %(C.sq(Mark)) --out %(C.sq(dest)) >/dev/null")
    } else {
      Kit.fail("need ImageMagick (magick / convert) or sips to build the 1024x1024 iOS app icon")
    }
  }

  // platform: "android" | "ios" | "all"
  static syncAssets(platform) {
    if (!Opts["sync"]) return
    C.group("Copy icons (images/) and the index snapshot into the %(platform) app")
    if (platform == "android" || platform == "all") {
      Phone.syncSeed("android")
      Phone.syncIconsAndroid()
    }
    if (platform == "ios" || platform == "all") {
      Phone.syncSeed("ios")
      Phone.syncIconsIos()
    }
    C.endgroup()
  }

  // ── check ──────────────────────────────────────────────────────────────────

  static check() {
    C.ensureIndex(IndexFile)
    C.group("Phone app layout")
    var problems = 0
    for (rel in Required) {
      if (C.fileExists(Root + "/" + rel)) {
        System.print("  ok       " + rel)
      } else {
        C.error("missing " + rel)
        problems = problems + 1
      }
    }
    C.endgroup()

    C.group("Rules")
    // No WebView: the whole point of these apps is a native UI.
    var hits = C.lines("grep -rIlE 'import android\\.webkit|androidx\\.webkit|import WebKit|WKWebView\\(|SFSafariViewController|[^A-Za-z]WebView\\(' " +
                       C.sq(Android + "/src") + " " + C.sq(Ios + "/BitIO") + " 2>/dev/null")
    var found = 0
    for (f in hits) {
      if (f != "") {
        C.error("web view reference in %(f) - the phone apps must stay native")
        problems = problems + 1
        found = found + 1
      }
    }
    if (found == 0) System.print("  ok       no WebView anywhere")

    // The apps must not carry their own icons / index snapshot: they come from images/ and index/.
    var dupes = C.lines("git -C " + C.sq(Root) + " ls-files -- 'app/phones/android/src/main/res/mipmap-*' " +
      "'app/phones/android/src/main/res/drawable-nodpi' 'app/phones/android/src/main/assets' " +
      "'app/phones/ios/BitIO/Resources' 'app/phones/ios/BitIO/Assets.xcassets/AppIcon.appiconset' " +
      "'app/phones/ios/BitIO/Assets.xcassets/AppLogo.imageset'")
    var tracked = 0
    for (f in dupes) {
      if (f != "") {
        C.warning("generated file is tracked in git: %(f) (git rm --cached it; scripts/build-phone-app.wren copies it at build time)")
        tracked = tracked + 1
      }
    }
    if (tracked == 0) System.print("  ok       no duplicated icons / index snapshot in the apps")

    var v = Phone.version()
    System.print("  version  %(v["name"]) (code %(v["code"]), iOS %(v["iosName"]))")
    C.endgroup()

    if (problems > 0) {
      C.summary("### Phone app check\n\n:x: %(problems) problem(s)")
      Host.exit(1)
    }
    C.summary("### Phone app check\n\n:white_check_mark: layout OK - version `%(v["name"])` (build %(v["code"]))")
    System.print("OK")
  }

  static printVersion() {
    var v = Phone.version()
    var text = "name=%(v["name"])\ncode=%(v["code"])\nios_name=%(v["iosName"])\n"
    Host.out(text)
    var gh = C.env("GITHUB_OUTPUT")
    if (gh != null) Host.append(gh, text)
  }

  // ── android ────────────────────────────────────────────────────────────────

  static gradle() {
    var wrapper = Android + "/gradlew"
    if (C.fileExists(wrapper)) return "sh " + C.sq(wrapper)
    if (Kit.have("gradle")) return "gradle"
    Kit.fail("Gradle not found (install it or commit a gradle wrapper into app/phones/android)")
  }

  static android() {
    var v = Phone.version()
    var out = Kit.outDir(Opts["out"])
    Phone.syncAssets("android")

    C.group("Android %(v["name"]) (build %(v["code"]))")
    var prefix = ""
    var keystore = C.env("BIT_KEYSTORE_BASE64")
    var signed = false
    if (keystore != null) {
      var tmp = C.env("RUNNER_TEMP", "/tmp")
      var ks = tmp + "/bit-release.jks"
      var b64 = tmp + "/bit-release.jks.b64"
      C.writeFile(b64, keystore)
      Kit.must("base64 -d < " + C.sq(b64) + " > " + C.sq(ks))
      Host.remove(b64)
      prefix = "BIT_KEYSTORE_FILE=" + C.sq(ks) + " "
      signed = true
      System.print("release keystore decoded")
    } else {
      C.warning("BIT_KEYSTORE_BASE64 not set - signing the release build with the debug key (fine for sideloading, not for the Play Store)")
    }

    var debug = Opts["debug"]
    var variant = debug ? "Debug" : "Release"
    var tasks = debug ? "assembleDebug" : "assembleRelease bundleRelease"
    Kit.must("%(prefix)%(Phone.gradle()) -p %(C.sq(Android)) --no-daemon --stacktrace " +
             "-PversionName=%(C.sq(v["name"])) -PversionCode=%(v["code"]) %(tasks)", "Gradle %(variant) build")
    C.endgroup()

    C.group("Collect artifacts")
    var kind = debug ? "debug" : "release"
    var apkSource = C.capture("ls " + C.sq(Android + "/build/outputs/apk/" + kind) + "/*.apk | head -n1")
    if (apkSource == "") Kit.fail("no APK produced")
    var label = signed ? "android" : "android-debugkey"
    if (debug) label = "android-debug"
    var apk = "%(out)/bit-io-%(v["name"])-%(label).apk"
    Kit.must("cp " + C.sq(apkSource) + " " + C.sq(apk))
    Kit.checksum(apk)
    var rows = ["| `%(C.basename(apk))` | %(Kit.megabytes(apk)) |"]

    if (!debug) {
      var aabSource = C.capture("ls " + C.sq(Android + "/build/outputs/bundle/release") + "/*.aab | head -n1")
      if (aabSource == "") Kit.fail("no AAB produced")
      var aab = "%(out)/bit-io-%(v["name"])-%(label).aab"
      Kit.must("cp " + C.sq(aabSource) + " " + C.sq(aab))
      Kit.checksum(aab)
      rows.add("| `%(C.basename(aab))` | %(Kit.megabytes(aab)) |")
    }
    C.endgroup()

    var note = signed ? "" : " - **signed with the debug key**"
    C.summary("### Android build\n\nVersion `%(v["name"])` (build %(v["code"]))%(note)" +
              "\n\n| File | Size |\n| --- | --- |\n" + rows.join("\n"))
  }

  // ── ios ────────────────────────────────────────────────────────────────────

  static decode(tmp, source, target) {
    var a = C.sq(tmp + "/" + source)
    var b = C.sq(tmp + "/" + target)
    Kit.must("base64 -D -i %(a) -o %(b) 2>/dev/null || base64 -d < %(a) > %(b)")
  }

  // Imports the distribution certificate into a throw-away keychain and installs the profile.
  // Returns a map (identity, profile, keychain, team) or null without signing material.
  static setupSigning() {
    var p12 = C.env("IOS_CERT_P12_BASE64")
    var pass = C.env("IOS_CERT_PASSWORD")
    var prof = C.env("IOS_PROVISION_PROFILE_BASE64")
    var team = C.env("IOS_TEAM_ID")
    if (p12 == null || pass == null || prof == null || team == null) return null

    var tmp = C.env("RUNNER_TEMP", "/tmp")
    var keychain = tmp + "/bit-signing.keychain-db"
    var kcPass = "bit-ci-%(Host.time)"
    var kc = C.sq(keychain)

    C.writeFile(tmp + "/bit-cert.b64", p12)
    C.writeFile(tmp + "/bit-prof.b64", prof)
    Phone.decode(tmp, "bit-cert.b64", "bit-cert.p12")
    Phone.decode(tmp, "bit-prof.b64", "bit.mobileprovision")
    Host.remove(tmp + "/bit-cert.b64")
    Host.remove(tmp + "/bit-prof.b64")

    Kit.must("security create-keychain -p %(C.sq(kcPass)) %(kc)")
    Kit.must("security set-keychain-settings -lut 21600 %(kc)")
    Kit.must("security unlock-keychain -p %(C.sq(kcPass)) %(kc)")
    Kit.must("security import %(C.sq(tmp + "/bit-cert.p12")) -k %(kc) -P %(C.sq(pass)) -A -t cert -f pkcs12")
    Kit.must("security set-key-partition-list -S apple-tool:,apple: -k %(C.sq(kcPass)) %(kc) >/dev/null")
    Kit.must("security list-keychains -d user -s %(kc) $(security list-keychains -d user | tr -d '\"')")

    var identity = C.capture("security find-identity -v -p codesigning " + kc +
                             " | sed -n 's/.*\"\\(.*\\)\"/\\1/p' | head -n1")
    if (identity == "") Kit.fail("no code-signing identity found in the imported certificate")

    var decoded = tmp + "/bit.mobileprovision.plist"
    var profile = tmp + "/bit.mobileprovision"
    Kit.must("security cms -D -i " + C.sq(profile) + " > " + C.sq(decoded))
    var uuid = C.capture("/usr/libexec/PlistBuddy -c 'Print :UUID' " + C.sq(decoded))
    var name = C.capture("/usr/libexec/PlistBuddy -c 'Print :Name' " + C.sq(decoded))
    if (uuid == "" || name == "") Kit.fail("could not read the provisioning profile")
    var dest = C.env("HOME", "~") + "/Library/MobileDevice/Provisioning Profiles"
    Kit.must("mkdir -p " + C.sq(dest))
    Kit.must("cp " + C.sq(profile) + " " + C.sq(dest + "/" + uuid + ".mobileprovision"))

    System.print("signing identity: %(identity)\nprovisioning profile: %(name) (%(uuid))")
    return {"identity": identity, "profile": name, "keychain": keychain, "team": team}
  }

  static ios() {
    if (C.capture("uname -s") != "Darwin") Kit.fail("the iOS build needs macOS (Xcode) - run it from the macos-latest workflow")
    var v = Phone.version()
    var out = Kit.outDir(Opts["out"])
    Phone.syncAssets("ios")

    C.group("Generate the Xcode project (XcodeGen)")
    if (!Kit.have("xcodegen")) Kit.must("brew install xcodegen", "installing XcodeGen")
    Kit.must("cd " + C.sq(Ios) + " && xcodegen generate --spec project.yml --project .", "xcodegen")
    C.endgroup()

    var build = Ios + "/build"
    var archive = build + "/BitIO.xcarchive"
    Kit.must("rm -rf " + C.sq(build) + " && mkdir -p " + C.sq(build))

    var sign = Phone.setupSigning()
    var base = "xcodebuild -project %(C.sq(Ios + "/BitIO.xcodeproj")) -scheme BitIO -configuration Release -sdk iphoneos " +
               "-destination 'generic/platform=iOS' -archivePath %(C.sq(archive)) " +
               "MARKETING_VERSION=%(C.sq(v["iosName"])) CURRENT_PROJECT_VERSION=%(v["code"])"

    var ipa
    if (sign != null) {
      C.group("Archive + export (signed)")
      Kit.mustLogged(base + " CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=%(C.sq(sign["team"])) " +
        "CODE_SIGN_IDENTITY=%(C.sq(sign["identity"])) PROVISIONING_PROFILE_SPECIFIER=%(C.sq(sign["profile"])) " +
        "OTHER_CODE_SIGN_FLAGS=%(C.sq("--keychain " + sign["keychain"])) archive",
        build + "/archive.log", "xcodebuild archive")
      var method = C.env("IOS_EXPORT_METHOD", "ad-hoc")
      var plist = build + "/ExportOptions.plist"
      C.writeFile(plist, [
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">",
        "<plist version=\"1.0\">",
        "<dict>",
        "  <key>method</key><string>%(method)</string>",
        "  <key>teamID</key><string>%(sign["team"])</string>",
        "  <key>signingStyle</key><string>manual</string>",
        "  <key>signingCertificate</key><string>%(sign["identity"])</string>",
        "  <key>provisioningProfiles</key>",
        "  <dict><key>%(BundleId)</key><string>%(sign["profile"])</string></dict>",
        "  <key>compileBitcode</key><false/>",
        "  <key>stripSwiftSymbols</key><true/>",
        "</dict>",
        "</plist>",
        ""
      ].join("\n"))
      Kit.mustLogged("xcodebuild -exportArchive -archivePath %(C.sq(archive)) -exportPath %(C.sq(build + "/export")) " +
        "-exportOptionsPlist %(C.sq(plist))", build + "/export.log", "xcodebuild -exportArchive")
      var produced = C.capture("ls " + C.sq(build + "/export") + "/*.ipa | head -n1")
      if (produced == "") Kit.fail("export produced no .ipa")
      ipa = "%(out)/bit-io-%(v["name"])-ios-%(method).ipa"
      Kit.must("cp " + C.sq(produced) + " " + C.sq(ipa))
      C.endgroup()
    } else {
      C.warning("no iOS signing secrets - building an UNSIGNED .ipa (re-sign it with AltStore / Sideloadly / codesign)")
      C.group("Archive (unsigned)")
      Kit.mustLogged(base + " CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= archive",
        build + "/archive.log", "xcodebuild archive")
      C.endgroup()

      C.group("Package the .ipa")
      var app = archive + "/Products/Applications/BitIO.app"
      if (!C.fileExists(app + "/Info.plist")) Kit.fail("archive has no BitIO.app")
      var payload = build + "/ipa"
      Kit.must("rm -rf " + C.sq(payload) + " && mkdir -p " + C.sq(payload + "/Payload"))
      Kit.must("cp -R " + C.sq(app) + " " + C.sq(payload + "/Payload/BitIO.app"))
      ipa = "%(out)/bit-io-%(v["name"])-ios-unsigned.ipa"
      Kit.must("rm -f " + C.sq(ipa) + " && cd " + C.sq(payload) + " && zip -qry " + C.sq(ipa) + " Payload")
      C.endgroup()
    }
    if (sign != null) C.run("security delete-keychain " + C.sq(sign["keychain"]) + " >/dev/null 2>&1")

    C.group("Verify the .ipa")
    Kit.must("unzip -l " + C.sq(ipa) + " | grep -q 'Payload/BitIO.app/Info.plist'", "ipa structure")
    Kit.must("unzip -l " + C.sq(ipa) + " | tail -n 1")
    Kit.checksum(ipa)
    C.endgroup()

    var state = sign != null ? "signed" : "**unsigned** (re-sign before installing)"
    C.summary("### iOS build\n\nVersion `%(v["iosName"])` (build %(v["code"])) - %(state)" +
              "\n\n| File | Size |\n| --- | --- |\n| `%(C.basename(ipa))` | %(Kit.megabytes(ipa)) |")
  }

  static usage() {
    System.print("""
usage: build-phone-app.wren <command> [options]

commands:
  check               layout + seed-data sanity checks
  sync                copy images/icon.png + index/repository.json into both apps
  version             print the version that would be built
  android             Gradle release build (APK + AAB)
  ios                 XcodeGen + xcodebuild (IPA, macOS only)
  all                 android, then ios

options:
  --out DIR           output directory (default: dist/phone)
  --debug             android: debug build
  --no-sync           skip copying icons and the index snapshot
""")
  }
}

var Command = Opts["command"]
if (Command == "check") {
  Phone.check()
} else if (Command == "sync") {
  Opts["sync"] = true
  Phone.syncAssets("all")
} else if (Command == "version") {
  Phone.printVersion()
} else if (Command == "android") {
  Phone.android()
} else if (Command == "ios") {
  Phone.ios()
} else if (Command == "all") {
  Phone.android()
  Phone.ios()
} else if (Command == "help") {
  Phone.usage()
} else {
  if (Command != null) Host.err("unknown command: %(Command)\n")
  Phone.usage()
  Host.exit(2)
}
