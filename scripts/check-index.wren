import "host" for Host
import "common" for C

var File = C.env("INDEX_FILE", "index/repository.json")
C.ensureIndex(File)
var Index = C.readIndex({"file": File})
if (Index.count == 0) Fiber.abort("index is empty")
for (e in Index) {
  if (e["name"] == "" || !e["target"].startsWith("https://")) Fiber.abort("bad entry: %(e["name"])")
}
System.print("%(Index.count) index entries parsed")
if (C.sq("a'b") != "'a'\\''b'") Fiber.abort("C.sq quotes wrongly")
