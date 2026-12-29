import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}
struct Chunk {
    let tag: String
    let start: Int
    let end: Int
}
struct Mesh {
    var points: [Float]
    var faces: [UInt32]
    var uv: [Float]?
    var color: [Float]
    var groupPath: [String] = []
}
struct Reader {
    let d: [UInt8]
    func uint(_ i: Int, _ n: Int = 4) -> UInt32 {
        var x: UInt32 = 0
        for j in i..<(i+n) { x = (x << 8) | UInt32(d[j]) }
        return x
    }
    func float(_ i: Int) -> Float { Float(bitPattern: uint(i)) }
    func chunks(_ a: Int, _ b: Int) throws -> [Chunk] {
        var p = a
        var result: [Chunk] = []
        while p+8 <= b {
            let tag = String(decoding: d[p..<(p+4)], as: UTF8.self)
            let n = Int(uint(p+4))
            guard n <= b-p-8 else { throw Failure("Invalid 3DMF chunk at \(p).") }
            result.append(Chunk(tag: tag, start: p+8, end: p+8+n))
            p += 8+n
        }
        guard p == b else { throw Failure("Invalid chunk boundary.") }
        return result
    }
    func color(_ a: Int, _ b: Int, _ depth: Int = 0) -> [Float]? {
        guard depth < 64, let list = try? chunks(a,b) else { return nil }
        for c in list {
            if c.tag == "kdif" && c.end-c.start == 12 {
                let rgb = (0..<3).map { float(c.start+4*$0) }
                if rgb.allSatisfy({ $0.isFinite }) { return rgb.map { min(1,max(0,$0)) } }
            }
            if c.tag == "cntr", let rgb = color(c.start,c.end,depth+1) { return rgb }
        }
        return nil
    }
    func mesh(_ c: Chunk, _ siblings: [Chunk]) throws -> Mesh {
        let s = c.start
        guard c.end-s >= 52 else { throw Failure("Incomplete TriMesh.") }
        let nt = Int(uint(s)), nta = Int(uint(s+4)), ne = Int(uint(s+8)), nea = Int(uint(s+12)), np = Int(uint(s+16))
        guard nt < 20_000_000, np < 20_000_000, ne < 30_000_000 else { throw Failure("Mesh exceeds size limits.") }
        guard nta == 0 && nea == 0 else { throw Failure("Face or edge attributes are not supported.") }
        func width(_ n: Int) -> Int { n < 256 ? 1 : n < 65536 ? 2 : 4 }
        let w = width(np), ew = width(nt)
        let pointStart = s+24+nt*3*w+ne*(2*w+2*ew)
        guard pointStart+np*12+28 == c.end else { throw Failure("Unrecognized TriMesh structure.") }
        var faces: [UInt32] = []
        faces.reserveCapacity(nt*3)
        for k in 0..<(nt*3) {
            let v = uint(s+24+k*w,w)
            guard v < np else { throw Failure("Invalid vertex index.") }
            faces.append(v)
        }
        var points: [Float] = []
        points.reserveCapacity(np*3)
        for k in 0..<(np*3) {
            let v = float(pointStart+k*4)
            guard v.isFinite else { throw Failure("Non-finite coordinate.") }
            points.append(v)
        }
        var uv: [Float]? = nil
        for a in siblings where a.tag == "atar" && a.end-a.start >= 20 {
            if uint(a.start) == 1 && uint(a.start+8) == 2 && a.end-a.start == 20+np*8 {
                let values = (0..<(np*2)).map { float(a.start+20+$0*4) }
                if values.allSatisfy({ $0.isFinite }) { uv = values }
            }
        }
        let rgb = siblings.first(where: { $0.tag == "cntr" }).flatMap { color($0.start,$0.end) } ?? [0.8,0.8,0.8]
        return Mesh(points: points, faces: faces, uv: uv, color: rgb)
    }
    func read() throws -> ([Mesh], Int) {
        if d.starts(with:Array("3DMetafile".utf8)) { return try readText3DMF(d) }
        guard d.count >= 24 && Array(d[0..<4]) == Array("3DMF".utf8) else {
            throw Failure("Only big-endian binary 3DMF and supported text 3DMF are recognized.")
        }
        var meshes: [Mesh] = []
        var skipped = 0
        var groupNumber = 0
        func visit(_ a: Int, _ b: Int, _ depth: Int, _ inherited: [String]) throws {
            guard depth < 64 else { throw Failure("Excessive nesting.") }
            var path = inherited
            let floor = inherited.count
            let list = try chunks(a,b)
            for c in list {
                if c.tag == "bgng" {
                    groupNumber += 1
                    path.append(String(format:"Group_%03d",groupNumber))
                } else if c.tag == "endg" {
                    if path.count > floor { path.removeLast() }
                } else if c.tag == "cntr" {
                    let sub = try chunks(c.start,c.end)
                    if let first = sub.first, first.tag == "tmsh" {
                        do {
                            var m = try mesh(first,Array(sub.dropFirst()))
                            m.groupPath = path
                            meshes.append(m)
                        } catch { skipped += 1 }
                    } else { try visit(c.start,c.end,depth+1,path) }
                } else if c.tag == "tmsh" {
                    do {
                        var m = try mesh(c,[])
                        m.groupPath = path
                        meshes.append(m)
                    } catch { skipped += 1 }
                }
            }
        }
        try visit(24,d.count,0,[])
        guard !meshes.isEmpty else { throw Failure("No supported TriMesh found.") }
        return (meshes,skipped)
    }
}

func append32(_ n: UInt32, to data: inout Data) {
    var v = n.littleEndian
    withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
}
func appendFloats(_ values: [Float], to data: inout Data) {
    for x in values { append32(x.bitPattern,to: &data) }
}
func writeOBJ(_ meshes: [Mesh], _ dir: URL, _ base: String) throws {
    var obj = "mtllib \(base).mtl\n"
    var mtl = ""
    var offset = 1, uvOffset = 1
    for (i,m) in meshes.enumerated() {
        let mat = "Material_\(i)"
        obj += "o Mesh_\(i+1)\nusemtl \(mat)\n"
        mtl += "newmtl \(mat)\nKd \(m.color[0]) \(m.color[1]) \(m.color[2])\n\n"
        for p in stride(from: 0, to: m.points.count, by: 3) {
            obj += "v \(m.points[p]) \(m.points[p+1]) \(m.points[p+2])\n"
        }
        if let uv = m.uv {
            for p in stride(from: 0, to: uv.count, by: 2) { obj += "vt \(uv[p]) \(uv[p+1])\n" }
        }
        for p in stride(from: 0, to: m.faces.count, by: 3) {
            let ids = m.faces[p..<(p+3)].map { Int($0) }
            let f = ids.map { m.uv == nil ? "\($0+offset)" : "\($0+offset)/\($0+uvOffset)" }.joined(separator: " ")
            obj += "f "+f+"\n"
        }
        offset += m.points.count/3
        if m.uv != nil { uvOffset += m.points.count/3 }
    }
    try obj.write(to: dir.appendingPathComponent(base+".obj"), atomically: true, encoding: .utf8)
    try mtl.write(to: dir.appendingPathComponent(base+".mtl"), atomically: true, encoding: .utf8)
}
func writeGLB(_ meshes: [Mesh], _ dir: URL, _ base: String) throws {
    var bin = Data()
    var views: [[String:Any]] = [], accessors: [[String:Any]] = [], objects: [[String:Any]] = [], nodes: [[String:Any]] = [], materials: [[String:Any]] = []
    var palette: [String:Int] = [:]
    func align() { while bin.count % 4 != 0 { bin.append(0) } }
    func view(_ start: Int, _ target: Int) -> Int {
        views.append(["buffer":0,"byteOffset":start,"byteLength":bin.count-start,"target":target])
        return views.count-1
    }
    func accessor(_ v: Int, _ component: Int, _ count: Int, _ type: String, _ extra: [String:Any] = [:]) -> Int {
        var a: [String:Any] = ["bufferView":v,"componentType":component,"count":count,"type":type]
        for (k,x) in extra { a[k] = x }
        accessors.append(a); return accessors.count-1
    }
    for (i,m) in meshes.enumerated() where !m.faces.isEmpty && !m.points.isEmpty {
        align(); let ps = bin.count
        appendFloats(m.points,to: &bin)
        let pv = view(ps,34962)
        var lo = [Float](repeating: Float.greatestFiniteMagnitude,count: 3)
        var hi = [Float](repeating: -Float.greatestFiniteMagnitude,count: 3)
        for j in m.points.indices { let k=j%3; lo[k]=min(lo[k],m.points[j]); hi[k]=max(hi[k],m.points[j]) }
        let pa = accessor(pv,5126,m.points.count/3,"VEC3",["min":lo,"max":hi])
        var attributes = ["POSITION":pa]
        if let uv = m.uv {
            align(); let us = bin.count; appendFloats(uv,to: &bin)
            attributes["TEXCOORD_0"] = accessor(view(us,34962),5126,uv.count/2,"VEC2")
        }
        align(); let fs = bin.count
        for f in m.faces { append32(f,to: &bin) }
        let fi = accessor(view(fs,34963),5125,m.faces.count,"SCALAR")
        let key = m.color.map { String($0) }.joined(separator: ",")
        let mat: Int
        if let found = palette[key] { mat = found } else {
            mat = materials.count; palette[key] = mat
            materials.append(["name":"Material_\(mat+1)","pbrMetallicRoughness":["baseColorFactor":m.color+[1],"metallicFactor":0,"roughnessFactor":0.8] as [String:Any],"doubleSided":true])
        }
        objects.append(["name":"Mesh_\(i+1)","primitives":[["attributes":attributes,"indices":fi,"material":mat] as [String:Any]]])
        nodes.append(["mesh":objects.count-1,"name":"Mesh_\(i+1)"])
    }
    align()
    let root: [String:Any] = ["asset":["version":"2.0","generator":"3DMF Converter"],"scene":0,"scenes":[["nodes":Array(nodes.indices)]],"nodes":nodes,"meshes":objects,"materials":materials,"buffers":[["byteLength":bin.count]],"bufferViews":views,"accessors":accessors]
    var json = try JSONSerialization.data(withJSONObject: root)
    while json.count%4 != 0 { json.append(32) }
    var glb = Data("glTF".utf8)
    append32(2,to: &glb); append32(UInt32(12+8+json.count+8+bin.count),to: &glb)
    append32(UInt32(json.count),to: &glb); glb.append(contentsOf: [74,83,79,78]); glb.append(json)
    append32(UInt32(bin.count),to: &glb); glb.append(contentsOf: [66,73,78,0]); glb.append(bin)
    try glb.write(to: dir.appendingPathComponent(base+".glb"), options: .atomic)
}
func writeSTL(_ meshes: [Mesh], _ dir: URL, _ base: String) throws {
    let total = meshes.reduce(0) { $0+$1.faces.count/3 }
    guard total < Int(UInt32.max) else { throw Failure("STL exceeds size limits.") }
    var data = Data(repeating: 0,count: 80); append32(UInt32(total),to: &data)
    for m in meshes {
        for j in stride(from: 0,to: m.faces.count,by: 3) {
            let ids = (0..<3).map { Int(m.faces[j+$0])*3 }
            let a=ids[0], b=ids[1], c=ids[2]
            let ux=m.points[b]-m.points[a], uy=m.points[b+1]-m.points[a+1], uz=m.points[b+2]-m.points[a+2]
            let vx=m.points[c]-m.points[a], vy=m.points[c+1]-m.points[a+1], vz=m.points[c+2]-m.points[a+2]
            let nx=uy*vz-uz*vy, ny=uz*vx-ux*vz, nz=ux*vy-uy*vx
            let len=max(sqrt(nx*nx+ny*ny+nz*nz),1e-20)
            appendFloats([nx/len,ny/len,nz/len],to: &data)
            for k in ids { appendFloats(Array(m.points[k..<(k+3)]),to: &data) }
            data.append(contentsOf: [0,0])
        }
    }
    try data.write(to: dir.appendingPathComponent(base+".stl"),options: .atomic)
}
func extractTextures(_ reader: Reader, _ dir: URL) throws -> Int {
    var maps: [Chunk] = []
    func visit(_ a: Int, _ b: Int, _ depth: Int) throws {
        guard depth < 64 else { throw Failure("Excessive nesting.") }
        for c in try reader.chunks(a,b) {
            if c.tag == "txpm" { maps.append(c) }
            if c.tag == "cntr" { try visit(c.start,c.end,depth+1) }
        }
    }
    try visit(24,reader.d.count,0)
    var count=0
    for c in maps {
        let s=c.start
        guard c.end-s >= 28 else { continue }
        let w=Int(reader.uint(s)), h=Int(reader.uint(s+4)), row=Int(reader.uint(s+8))
        let bits=reader.uint(s+12), kind=reader.uint(s+16), order=reader.uint(s+24)
        guard w > 0 && h > 0 && w <= 8192 && h <= 8192 && bits == 32 && kind == 0 && order == 0 &&
              row >= w*4 && row*h <= c.end-s-28 else { continue }
        guard let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,
                 samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                 bytesPerRow:w*4,bitsPerPixel:32), let pixels=image.bitmapData else { continue }
        for y in 0..<h {
            for x in 0..<w {
                let src=s+28+y*row+x*4, dst=y*w*4+x*4
                pixels[dst]=reader.d[src+1]; pixels[dst+1]=reader.d[src+2]
                pixels[dst+2]=reader.d[src+3]; pixels[dst+3]=255
            }
        }
        guard let png=image.representation(using:.png,properties:[:]) else { continue }
        let folder=dir.appendingPathComponent("Textures",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        count += 1
        try png.write(to:folder.appendingPathComponent(String(format:"Texture_%03d.png",count)),options:.atomic)
    }
    return count
}
func convert(_ url: URL, _ dest: URL, _ formats: Set<String>) throws -> String {
    let data = try Data(contentsOf: url)
    let reader = Reader(d: Array(data))
    let (meshes,skipped) = try reader.read()
    let fm = FileManager.default
    let base = url.deletingPathExtension().lastPathComponent
    var dir = dest.appendingPathComponent(base,isDirectory:true)
    var n=2
    while fm.fileExists(atPath: dir.path) {
        dir = dest.appendingPathComponent(base+"-\(n)",isDirectory:true); n += 1
    }
    try fm.createDirectory(at: dir,withIntermediateDirectories:true)
    let textures = reader.d.starts(with:Array("3DMetafile".utf8)) ? 0 : try extractTextures(reader,dir)
    if formats.contains("OBJ") { try writeOBJ(meshes,dir,base) }
    if formats.contains("GLB") { try writeGLB(meshes,dir,base) }
    if formats.contains("FBX") { try writeFBX(meshes,dir,base) }
    if formats.contains("STL") { try writeSTL(meshes,dir,base) }
    if formats.contains("PNG") || formats.contains("PDF") {
        let png=try renderPreview(meshes,width:1600,height:1200)
        if formats.contains("PNG") { try png.write(to:dir.appendingPathComponent(base+".png"),options:.atomic) }
        if formats.contains("PDF") { try previewPDF(png).write(to:dir.appendingPathComponent(base+".pdf"),options:.atomic) }
    }
    let triangles = meshes.reduce(0) { $0+$1.faces.count/3 }
    let uvCount = meshes.filter { $0.uv != nil }.count
    return "\(base) — \(meshes.count) meshes, \(triangles) triangles, \(uvCount) with UVs, \(textures) textures extracted. \(skipped) meshes skipped."
}

@MainActor final class Model: ObservableObject {
    @Published var files: [URL] = []
    @Published var formats: Set<String> = ["GLB"]
    @Published var destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/3DMF Conversions",isDirectory:true)
    @Published var messages: [String] = []
    @Published var running = false
    @Published var previewFile: URL? = nil
    func add(_ urls: [URL]) {
        for u in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath:u.path,isDirectory:&isDir), isDir.boolValue {
                if let en = FileManager.default.enumerator(at:u,includingPropertiesForKeys:nil) {
                    for case let f as URL in en where f.pathExtension.lowercased()=="3dmf" { insert(f) }
                }
            } else if u.pathExtension.lowercased()=="3dmf" { insert(u) }
        }
    }
    func insert(_ u: URL) { if !files.contains(u) { files.append(u) } }
    func chooseFiles() {
        let p=NSOpenPanel(); p.allowsMultipleSelection=true; p.canChooseDirectories=true
        p.message="Choose 3DMF files or folders."
        if p.runModal() == .OK { add(p.urls) }
    }
    func chooseDest() {
        let p=NSOpenPanel(); p.canChooseFiles=false; p.canChooseDirectories=true; p.canCreateDirectories=true
        p.directoryURL=destination
        if p.runModal() == .OK, let u=p.url { destination=u }
    }
    func createGallery() {
        guard !running && !files.isEmpty else { return }
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.html]
        panel.nameFieldStringValue="3DMF Converter Gallery.html"
        guard panel.runModal() == .OK, let target=panel.url else { return }
        let inputs=files
        running=true
        messages=["Creating gallery…"]
        Task {
            do {
                let result=try await Task.detached(priority:.userInitiated) {
                    try writeGallery(inputs,to:target) { done,total in
                        DispatchQueue.main.async { self.messages=["Gallery · \(done) / \(total)"] }
                    }
                }.value
                messages=["✓ \(result) — \(target.lastPathComponent)"]
            } catch { messages=["✗ \(error)"] }
            running=false
        }
    }
    func start() {
        guard !running && !files.isEmpty && !formats.isEmpty else { return }
        running=true; messages=[]
        let inputs=files, dest=destination, kinds=formats
        Task {
            for file in inputs {
                let result = await Task.detached(priority:.userInitiated) {
                    do {
                        try FileManager.default.createDirectory(at:dest,withIntermediateDirectories:true)
                        return "✓ " + (try convert(file,dest,kinds))
                    } catch { return "✗ \(file.lastPathComponent) — \(error)" }
                }.value
                messages.append(result)
            }
            running=false
        }
    }
}
struct MainView: View {
    @StateObject var model=Model()
    @State var hovering=false
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Image(systemName:"cube.transparent").font(.system(size:32)).foregroundStyle(.blue)
                VStack(alignment:.leading) {
                    Text("3DMF Converter").font(.system(size:32,weight:.bold))
                    Text("Convert legacy QuickDraw 3D models").foregroundStyle(.secondary)
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius:14).fill(hovering ? Color.blue.opacity(0.16) : Color.secondary.opacity(0.08))
                RoundedRectangle(cornerRadius:14).strokeBorder(style:StrokeStyle(lineWidth:1.5,dash:[7,5])).foregroundStyle(hovering ? Color.blue : Color.secondary)
                VStack(spacing:8) {
                    Image(systemName:"arrow.down.doc").font(.system(size:30))
                    Text("Drop 3DMF files or folders here")
                    Button("Browse…") { model.chooseFiles() }.disabled(model.running)
                }.padding()
            }
            .frame(height:145)
            .onDrop(of:[UTType.fileURL],isTargeted:$hovering) { providers in
                guard !model.running else { return false }
                for provider in providers {
                    _ = provider.loadObject(ofClass:URL.self) { url,_ in
                        if let url=url { DispatchQueue.main.async { model.add([url]) } }
                    }
                }
                return true
            }
            HStack {
                Text("Files (\(model.files.count))").font(.system(size:18,weight:.semibold))
                Spacer()
                Button("Clear all") { model.files=[] }.disabled(model.running || model.files.isEmpty)
            }
            List {
                ForEach(model.files,id:\.self) { f in
                    HStack {
                        Text(f.lastPathComponent).lineLimit(1)
                        Spacer()
                        Button { model.previewFile=f } label: { Image(systemName:"eye") }
                            .buttonStyle(.plain).help("Preview model").disabled(model.running)
                        Button { model.files.removeAll { $0==f } } label: { Image(systemName:"xmark.circle") }
                            .buttonStyle(.plain).disabled(model.running)
                    }
                }
            }.frame(minHeight:95,idealHeight:130,maxHeight:180)
            HStack(spacing:20) {
                Text("Formats").font(.system(size:18,weight:.semibold))
                ForEach(["FBX","GLB","OBJ","STL","PNG","PDF"],id:\.self) { format in
                    Toggle(format,isOn:Binding(get:{ model.formats.contains(format) },set:{ on in
                        if on { model.formats.insert(format) } else { model.formats.remove(format) }
                    })).toggleStyle(.checkbox).disabled(model.running)
                }
            }
            HStack {
                VStack(alignment:.leading) {
                    Text("Output folder").font(.system(size:18,weight:.semibold))
                    Text(model.destination.path).font(.system(size:15)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                }
                Spacer()
                Button("Change…") { model.chooseDest() }.disabled(model.running)
            }
            HStack {
                Button("Show folder") { NSWorkspace.shared.open(model.destination) }
                    .disabled(!FileManager.default.fileExists(atPath:model.destination.path))
                Button("Create HTML gallery…") { model.createGallery() }
                    .disabled(model.running || model.files.isEmpty)
                Spacer()
                if model.running { ProgressView().controlSize(.small) }
                Button("Convert") { model.start() }.buttonStyle(.borderedProminent)
                    .disabled(model.running || model.files.isEmpty || model.formats.isEmpty)
            }
            if !model.messages.isEmpty {
                ScrollView {
                    Text(model.messages.joined(separator:"\n")).font(.system(size:15,design:.monospaced))
                        .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }.frame(minHeight:65,maxHeight:130)
            }
            Text("Experimental · Binary and text TriMesh. Texture and hierarchy support is limited. See README for details.")
                .font(.system(size:15)).foregroundStyle(.secondary)
        }.font(.system(size:16)).controlSize(.large).padding(26).frame(minWidth:740,idealWidth:820,minHeight:650)
        .sheet(isPresented:Binding(get:{ model.previewFile != nil },set:{ if !$0 { model.previewFile=nil } })) {
            if let file=model.previewFile { PreviewSheet(url:file) }
        }
    }
}
struct StudioApp: App {
    var body: some Scene { WindowGroup("3DMF Converter") { MainView() } }
}
let args=CommandLine.arguments
if args.count >= 4 && args[1]=="--gallery" {
    do {
        print(try writeGallery(args.dropFirst(3).map { URL(fileURLWithPath:$0) },to:URL(fileURLWithPath:args[2])))
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else if args.count >= 5 && args[1]=="--convert" {
    do {
        let formats=Set(args[4].uppercased().split(separator:",").map(String.init))
        print(try convert(URL(fileURLWithPath:args[2]),URL(fileURLWithPath:args[3],isDirectory:true),formats))
    } catch { fputs("\(error)\n",stderr); exit(1) }
} else {
    StudioApp.main()
}
