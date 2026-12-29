import Foundation

private enum FBValue {
    case i(Int32), l(Int64), d(Double), s(String), doubles([Double]), ints([Int32])
    func append(to out: inout Data) {
        func le<T: FixedWidthInteger>(_ v: T) -> Data {
            var n=v.littleEndian
            return withUnsafeBytes(of:&n) { Data($0) }
        }
        switch self {
        case .i(let v): out.append(73); out.append(le(v))
        case .l(let v): out.append(76); out.append(le(v))
        case .d(let v): out.append(68); out.append(le(v.bitPattern))
        case .s(let v):
            let b=Data(v.utf8); out.append(83); out.append(le(UInt32(b.count))); out.append(b)
        case .doubles(let a):
            out.append(100); out.append(le(UInt32(a.count))); out.append(le(UInt32(0))); out.append(le(UInt32(a.count*8)))
            for v in a { out.append(le(v.bitPattern)) }
        case .ints(let a):
            out.append(105); out.append(le(UInt32(a.count))); out.append(le(UInt32(0))); out.append(le(UInt32(a.count*4)))
            for v in a { out.append(le(v)) }
        }
    }
}
private struct FBNode {
    let name: String
    var props: [FBValue]
    var children: [FBNode]
    init(_ name: String, _ props: [FBValue] = [], _ children: [FBNode] = []) {
        self.name=name; self.props=props; self.children=children
    }
    func append(to out: inout Data) {
        let start=out.count
        out.append(Data(repeating:0,count:13))
        let nm=Data(name.utf8); out.append(nm)
        let propStart=out.count
        for p in props { p.append(to:&out) }
        let propLength=out.count-propStart
        if !children.isEmpty {
            for child in children { child.append(to:&out) }
            out.append(Data(repeating:0,count:13))
        }
        func put(_ v: UInt32, _ at: Int) {
            var n=v.littleEndian
            withUnsafeBytes(of:&n) { out.replaceSubrange(at..<(at+4),with:$0) }
        }
        put(UInt32(out.count),start); put(UInt32(props.count),start+4); put(UInt32(propLength),start+8)
        out[start+12]=UInt8(nm.count)
    }
}
func writeFBX(_ meshes: [Mesh], _ dir: URL, _ base: String) throws {
    typealias N=FBNode
    typealias V=FBValue
    func prop(_ name: String, _ type: String, _ label: String, _ flags: String, _ values: [V]) -> N {
        N("P",[.s(name),.s(type),.s(label),.s(flags)]+values)
    }
    let axes: [N] = [
        prop("UpAxis","int","Integer","",[.i(1)]), prop("UpAxisSign","int","Integer","",[.i(1)]),
        prop("FrontAxis","int","Integer","",[.i(2)]), prop("FrontAxisSign","int","Integer","",[.i(1)]),
        prop("CoordAxis","int","Integer","",[.i(0)]), prop("CoordAxisSign","int","Integer","",[.i(1)]),
        prop("UnitScaleFactor","double","Number","",[.d(100)]),
        prop("OriginalUnitScaleFactor","double","Number","",[.d(100)])
    ]
    let globals=N("GlobalSettings",[],[N("Version",[.i(1000)]),N("Properties70",[],axes)])
    var objects: [N]=[], connections: [N]=[]
    // A named parent makes ordinary FBX imports identifiable in the Outliner.
    let rootID: Int64 = 900000000
    let rootName = base.replacingOccurrences(of:"\u{0}",with:"_")
    objects.append(N("Model",[.l(rootID),.s(rootName+"\u{0}\u{1}Model"),.s("Null")],[
        N("Version",[.i(232)]),N("Properties70",[],[
            prop("Lcl Translation","Lcl Translation","","A",[.d(0),.d(0),.d(0)]),
            prop("Lcl Rotation","Lcl Rotation","","A",[.d(0),.d(0),.d(0)]),
            prop("Lcl Scaling","Lcl Scaling","","A",[.d(1),.d(1),.d(1)])
        ])
    ]))
    connections.append(N("C",[.s("OO"),.l(rootID),.l(0)]))
    var groupIDs: [String:Int64] = [:]
    func groupParent(_ path:[String]) -> Int64 {
        var parent = rootID
        var prefix:[String] = []
        for name in path {
            prefix.append(name)
            let key=prefix.joined(separator:"/")
            if let id=groupIDs[key] { parent=id; continue }
            let id=Int64(800000000+groupIDs.count)
            groupIDs[key]=id
            objects.append(N("Model",[.l(id),.s(name+"\u{0}\u{1}Model"),.s("Null")],[
                N("Version",[.i(232)]),N("Properties70",[],[
                    prop("Lcl Translation","Lcl Translation","","A",[.d(0),.d(0),.d(0)]),
                    prop("Lcl Rotation","Lcl Rotation","","A",[.d(0),.d(0),.d(0)]),
                    prop("Lcl Scaling","Lcl Scaling","","A",[.d(1),.d(1),.d(1)])
                ])
            ]))
            connections.append(N("C",[.s("OO"),.l(id),.l(parent)]))
            parent=id
        }
        return parent
    }
    var palette: [String:Int64]=[:]
    for (i,m) in meshes.enumerated() where !m.faces.isEmpty && !m.points.isEmpty {
        let gid=Int64(100000+i*2), mid=gid+1
        let key=m.color.map { String($0) }.joined(separator:",")
        let mat: Int64
        if let existing=palette[key] { mat=existing } else {
            mat=Int64(1000000000+palette.count)
            palette[key]=mat
            objects.append(N("Material",[.l(mat),.s("Material_\(palette.count)\u{0}\u{1}Material"),.s("")],[
                N("Version",[.i(102)]),N("ShadingModel",[.s("phong")]),N("MultiLayer",[.i(0)]),
                N("Properties70",[],[
                    prop("DiffuseColor","Color","", "A",m.color.map { .d(Double($0)) }),
                    prop("DiffuseFactor","Number","","A",[.d(1)]),
                    prop("Shininess","Number","","A",[.d(20)])
                ])
            ]))
        }
        var poly=m.faces.map { Int32($0) }
        for j in stride(from:2,to:poly.count,by:3) { poly[j] = ~poly[j] }
        var layers: [N]=[
            N("LayerElementMaterial",[.i(0)],[
                N("Version",[.i(101)]),N("Name",[.s("")]),
                N("MappingInformationType",[.s("AllSame")]),N("ReferenceInformationType",[.s("IndexToDirect")]),
                N("Materials",[.ints([0])])
            ])
        ]
        var layerRefs=[N("LayerElement",[],[N("Type",[.s("LayerElementMaterial")]),N("TypedIndex",[.i(0)])])]
        if let uv=m.uv {
            layers.append(N("LayerElementUV",[.i(0)],[
                N("Version",[.i(101)]),N("Name",[.s("UVChannel_1")]),
                N("MappingInformationType",[.s("ByPolygonVertex")]),N("ReferenceInformationType",[.s("IndexToDirect")]),
                N("UV",[.doubles(uv.map(Double.init))]),N("UVIndex",[.ints(m.faces.map { Int32($0) })])
            ]))
            layerRefs.append(N("LayerElement",[],[N("Type",[.s("LayerElementUV")]),N("TypedIndex",[.i(0)])]))
        }
        layers.append(N("Layer",[.i(0)],[N("Version",[.i(100)])]+layerRefs))
        objects.append(N("Geometry",[.l(gid),.s("Mesh_\(i+1)\u{0}\u{1}Geometry"),.s("Mesh")],[
            N("GeometryVersion",[.i(124)]),N("Vertices",[.doubles(m.points.map(Double.init))]),N("PolygonVertexIndex",[.ints(poly)])
        ]+layers))
        objects.append(N("Model",[.l(mid),.s("Mesh_\(i+1)\u{0}\u{1}Model"),.s("Mesh")],[
            N("Version",[.i(232)]),N("Properties70",[],[
                prop("Lcl Translation","Lcl Translation","","A",[.d(0),.d(0),.d(0)]),
                prop("Lcl Rotation","Lcl Rotation","","A",[.d(0),.d(0),.d(0)]),
                prop("Lcl Scaling","Lcl Scaling","","A",[.d(1),.d(1),.d(1)])
            ]),N("Shading",[.i(1)]),N("Culling",[.s("CullingOff")])
        ]))
        connections.append(N("C",[.s("OO"),.l(gid),.l(mid)]))
        connections.append(N("C",[.s("OO"),.l(mid),.l(groupParent(m.groupPath))]))
        connections.append(N("C",[.s("OO"),.l(mat),.l(mid)]))
    }
    var out=Data("Kaydara FBX Binary  \u{0}\u{1a}\u{0}".utf8)
    func appendU32(_ v: UInt32) {
        var n=v.littleEndian; withUnsafeBytes(of:&n) { out.append(contentsOf:$0) }
    }
    appendU32(7400)
    let roots=[
        N("FBXHeaderExtension",[],[N("FBXHeaderVersion",[.i(1003)]),N("FBXVersion",[.i(7400)]),N("Creator",[.s("3DMF Converter")])]),
        globals,
        N("Documents",[],[N("Count",[.i(1)]),N("Document",[.l(999999999),.s("Scene"),.s("Scene")],[N("RootNode",[.l(0)])])]),
        N("References"),N("Objects",[],objects),N("Connections",[],connections)
    ]
    for node in roots { node.append(to:&out) }
    out.append(Data(repeating:0,count:13))
    // Standard FBX 7.4 footer, with 16-byte alignment.
    out.append(contentsOf:[0xfa,0xbc,0xab,0x09,0xd0,0xc8,0xd4,0x66,0xb1,0x76,0xfb,0x83,0x1c,0xf7,0x26,0x7e])
    while out.count % 16 != 0 { out.append(0) }
    appendU32(0); appendU32(7400); out.append(Data(repeating:0,count:120))
    out.append(contentsOf:[0xf8,0x5a,0x8c,0x6a,0xde,0xf5,0xd9,0x7e,0xec,0xe9,0x0c,0xe3,0x75,0x8f,0x29,0x0b])
    try out.write(to:dir.appendingPathComponent(base+".fbx"),options:.atomic)
}
