import Foundation

func readText3DMF(_ bytes:[UInt8]) throws -> ([Mesh],Int) {
    guard let raw=String(data:Data(bytes),encoding:.utf8) ?? String(data:Data(bytes),encoding:.macOSRoman),
          raw.hasPrefix("3DMetafile") else { throw Failure("Unrecognized text 3DMF header.") }
    let comments=try NSRegularExpression(pattern:"# [^\\r\\n]*|#[^\\r\\n]*")
    let source=comments.stringByReplacingMatches(in:raw,range:NSRange(raw.startIndex...,in:raw),withTemplate:"")
    let ns=source as NSString
    let meshPattern=try NSRegularExpression(pattern:"\\bTriMesh\\s*\\(([^()]*)\\)")
    let colorPattern=try NSRegularExpression(pattern:"\\bDiffuseColor\\s*\\(\\s*([^()]*)\\)")
    let attrPattern=try NSRegularExpression(pattern:"\\bAttributeArray\\s*\\(([^()]*)\\)")
    let matches=meshPattern.matches(in:source,range:NSRange(location:0,length:ns.length))
    var meshes:[Mesh]=[], skipped=0
    func words(_ s:String) -> [Substring] { s.split(whereSeparator:{$0.isWhitespace}) }
    for (index,match) in matches.enumerated() {
        let t=words(ns.substring(with:match.range(at:1)))
        guard t.count >= 6, let nt=Int(t[0]), let nta=Int(t[1]), let ne=Int(t[2]),
              let nea=Int(t[3]), let np=Int(t[4]), nt>=0, ne>=0, np>0,
              nt<20_000_000, ne<30_000_000, np<20_000_000, nta==0, nea==0 else { skipped+=1; continue }
        let pointStart=6+nt*3+ne*4
        guard pointStart+np*3 <= t.count else { skipped+=1; continue }
        var faces:[UInt32]=[], points:[Float]=[]
        faces.reserveCapacity(nt*3); points.reserveCapacity(np*3)
        var valid=true
        for j in 6..<(6+nt*3) {
            guard let v=UInt32(t[j]), v<np else { valid=false; break }
            faces.append(v)
        }
        if !valid { skipped+=1; continue }
        for j in pointStart..<(pointStart+np*3) {
            guard let v=Float(t[j]), v.isFinite else { valid=false; break }
            points.append(v)
        }
        if !valid { skipped+=1; continue }
        let begin=NSMaxRange(match.range)
        let end=index+1<matches.count ? matches[index+1].range.location : ns.length
        let following=ns.substring(with:NSRange(location:begin,length:end-begin))
        let fns=following as NSString
        let range=NSRange(location:0,length:fns.length)
        var rgb:[Float]=[0.8,0.8,0.8]
        if let c=colorPattern.firstMatch(in:following,range:range) {
            let vals=words(fns.substring(with:c.range(at:1))).compactMap { Float($0) }
            if vals.count==3 && vals.allSatisfy({$0.isFinite}) { rgb=vals.map { min(1,max(0,$0)) } }
        }
        var uv:[Float]?=nil
        for a in attrPattern.matches(in:following,range:range) {
            let v=words(fns.substring(with:a.range(at:1)))
            // Vertex surface UV attribute, followed by two values per vertex.
            if v.count==5+np*2 && v[0]=="1" && v[2]=="2" {
                let coords=v.dropFirst(5).compactMap { Float($0) }
                if coords.count==np*2 && coords.allSatisfy({$0.isFinite}) { uv=coords; break }
            }
        }
        meshes.append(Mesh(points:points,faces:faces,uv:uv,color:rgb))
    }
    guard !meshes.isEmpty else { throw Failure("No supported text TriMesh found.") }
    return (meshes,skipped)
}
