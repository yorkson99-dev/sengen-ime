// SPDX-License-Identifier: MulanPSL-2.0
// Private development supplier audit. Never accesses user phrases or P1.
import Darwin
import Foundation
import SengenComposition
import LexiconAssembly

private struct PilotAuditRequest:Decodable {
  let schema:String
  let groups:[[String]]
}

@MainActor func runPilotPublicAudit(_ args:[String]) throws {
  guard args.count==5 else {throw Failure.invalid}
  let urls=args.dropFirst().map{URL(fileURLWithPath:$0).standardizedFileURL}
  let fm=FileManager.default
  for u in urls {
    guard u.resolvingSymlinksInPath().path==u.path else {throw Failure.outputUnsafe}
  }
  for u in urls.suffix(2) {
    var dir=u.deletingLastPathComponent()
    while dir.path != "/" {
      guard !fm.fileExists(atPath:dir.appendingPathComponent(".git").path) else {throw Failure.outputUnsafe}
      dir.deleteLastPathComponent()
    }
  }
  func input(_ u:URL,_ max:Int)throws->Data {
    let attrs=try fm.attributesOfItem(atPath:u.path)
    guard attrs[.type] as? FileAttributeType == .typeRegular,
      let size=(attrs[.size] as? NSNumber)?.intValue,size>0,size<=max else {throw Failure.cap}
    return try Data(contentsOf:u)
  }
  let factory=try input(urls[0],128*1024*1024)
  let moe=try input(urls[1],16*1024*1024)
  guard hash(factory)=="5bdbf383d59f0ea98fc4a990dba2fcbc7a5c07ae0d57e4c8c42bfa3f6cd1923a",
    hash(moe)=="2378be9352edf05001e30c98cc154a12fe0d6a78faa6beec2578d00775159910"
    else {throw Failure.sourceChanged}
  let raw=try input(urls[2],4*1024*1024)
  let request=try JSONDecoder().decode(PilotAuditRequest.self,from:raw)
  let bpmf=Set("ㄅㄆㄇㄈㄉㄊㄋㄌㄍㄎㄏㄐㄑㄒㄓㄔㄕㄖㄗㄘㄙㄧㄨㄩㄚㄛㄜㄝㄞㄟㄠㄡㄢㄣㄤㄥㄦ")
  let tones=Set("ˊˇˋ˙")
  func reading(_ s:String)->Bool {
    let stem=s.last.map{tones.contains($0)}==true ? String(s.dropLast()):s
    return (1...4).contains(s.count) && !stem.isEmpty && stem.allSatisfy{bpmf.contains($0)}
  }
  guard request.schema=="sengen.pilot.audit-request.v1",request.groups.count<=20_000,
    Set(request.groups).count==request.groups.count,
    request.groups.allSatisfy({(1...10).contains($0.count) && $0.allSatisfy(reading)}) else {throw Failure.invalid}
  let probe=try Probe(factory:factory,moe:moe)
  let revision=probe.facade.sengenYukibaReadOnlyRevision
  var groups=[[String:Any]](),total=0
  for keys in request.groups {
    var rows=[[String:Any]](),seen=Set<String>()
    var valid=true
    if let candidates=probe.facade.sengenYukibaAuditedCandidates(readings:keys),candidates.count<=256 {
      for item in candidates {
        let g=item.gram
        let origin:String
        switch item.origin {
        case .factory:origin="factory"
        case .moe:origin="moe"
        case .supplemental:origin="supplemental"
        case .personal,.unresolved:valid=false;continue
        }
        guard g.isUnigram,g.keyArray==keys,g.current.count==keys.count,
          g.probability.isFinite,abs(g.probability)<=100,
          g.current.unicodeScalars.allSatisfy({(0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0x20000...0x323AF).contains($0.value)}),
          seen.insert(g.current).inserted else {valid=false;continue}
        rows.append(["text":g.current,"score":g.probability,"origin":origin])
      }
    } else {valid=false}
    if !valid {rows=[]}
    total+=rows.count
    guard total<=200_000 else {throw Failure.cap}
    groups.append(["readings":keys,"status":valid ? "audited":"unavailable","candidates":rows])
  }
  guard probe.facade.sengenYukibaReadOnlyRevision==revision,
    try input(urls[2],4*1024*1024)==raw else {throw Failure.sourceChanged}
  let data=try JSONSerialization.data(withJSONObject:["schema":"sengen.pilot.public-audit.v1",
    "requestedGroups":request.groups,"groups":groups,"requestSHA256":hash(raw),"factorySHA256":hash(factory),"moeSHA256":hash(moe)],
    options:[.sortedKeys])
  guard data.count<=32*1024*1024 else {throw Failure.cap}
  let attrs=try fm.attributesOfItem(atPath:urls[3].deletingLastPathComponent().path)
  guard (attrs[.posixPermissions] as? NSNumber)?.intValue==0o700 else {throw Failure.outputUnsafe}
  let fd=open(urls[3].path,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0o600)
  guard fd>=0 else {throw Failure.outputUnsafe}
  let out=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
  try out.write(contentsOf:data);try out.synchronize();try out.close()
  print("Private supplier audit: groups=\(groups.count)")
}
