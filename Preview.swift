import Foundation
import AppKit
import SwiftUI
import simd

private func vdot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { simd_dot(a,b) }
private func vcross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { simd_cross(a,b) }
private func unit(_ a: SIMD3<Float>) -> SIMD3<Float> {
    let n=simd_length(a)
    return n > 0.000001 ? a/n : SIMD3<Float>(0,0,0)
}
private struct ScreenPoint {
    var x: Float
    var y: Float
    var z: Float
}

// Orthographic, two-sided CPU rasterizer. The source coordinate system is Y-up.
func renderPreview(_ meshes: [Mesh], azimuth: Double = 45, elevation: Double = 28,
                   width: Int = 1000, height: Int = 750) throws -> Data {
    guard width >= 64 && height >= 64 && width <= 4096 && height <= 4096 else {
        throw Failure("Invalid image dimensions.")
    }
    let az=Float(azimuth * .pi/180), el=Float(elevation * .pi/180)
    let toward=unit(SIMD3<Float>(sin(az)*cos(el),sin(el),cos(az)*cos(el)))
    let right=unit(vcross(SIMD3<Float>(0,1,0),toward))
    let up=unit(vcross(toward,right))
    let light=unit(SIMD3<Float>(-0.4,0.85,0.6))
    var projected: [[ScreenPoint]]=[]
    projected.reserveCapacity(meshes.count)
    var minX=Float.greatestFiniteMagnitude, minY=Float.greatestFiniteMagnitude
    var maxX = -Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
    for mesh in meshes {
        var pts: [ScreenPoint]=[]
        pts.reserveCapacity(mesh.points.count/3)
        for i in stride(from:0,to:mesh.points.count,by:3) {
            let p=SIMD3<Float>(mesh.points[i],mesh.points[i+1],mesh.points[i+2])
            let x=vdot(p,right), y=vdot(p,up), z=vdot(p,toward)
            minX=min(minX,x); maxX=max(maxX,x); minY=min(minY,y); maxY=max(maxY,y)
            pts.append(ScreenPoint(x:x,y:y,z:z))
        }
        projected.append(pts)
    }
    guard minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite &&
          maxX >= minX && maxY >= minY else { throw Failure("No visible geometry.") }
    let scale=min(Float(width)*0.88/max(maxX-minX,0.00001),Float(height)*0.88/max(maxY-minY,0.00001))
    let centerX=(minX+maxX)/2, centerY=(minY+maxY)/2
    var pixels=[UInt8](repeating:255,count:width*height*4)
    var depth=[Float](repeating: -Float.greatestFiniteMagnitude,count:width*height)
    for y in 0..<height {
        let t=Float(y)/Float(height)
        let r=UInt8(225-20*t), g=UInt8(232-20*t), b=UInt8(240-20*t)
        for x in 0..<width {
            let j=(y*width+x)*4
            pixels[j]=r; pixels[j+1]=g; pixels[j+2]=b
        }
    }
    for (mi,mesh) in meshes.enumerated() {
        var p=projected[mi]
        for i in p.indices {
            p[i].x=(p[i].x-centerX)*scale+Float(width)/2
            p[i].y=Float(height)/2-(p[i].y-centerY)*scale
        }
        let base=mesh.color
        for i in stride(from:0,to:mesh.faces.count,by:3) {
            let ia=Int(mesh.faces[i]), ib=Int(mesh.faces[i+1]), ic=Int(mesh.faces[i+2])
            let a=p[ia], b=p[ib], c=p[ic]
            let area=(b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
            if abs(area)<0.00001 { continue }
            let x0=max(0,Int(floor(min(a.x,min(b.x,c.x)))))
            let x1=min(width-1,Int(ceil(max(a.x,max(b.x,c.x)))))
            let y0=max(0,Int(floor(min(a.y,min(b.y,c.y)))))
            let y1=min(height-1,Int(ceil(max(a.y,max(b.y,c.y)))))
            if x0>x1 || y0>y1 { continue }
            func point(_ j:Int) -> SIMD3<Float> {
                SIMD3<Float>(mesh.points[j*3],mesh.points[j*3+1],mesh.points[j*3+2])
            }
            let normal=unit(vcross(point(ib)-point(ia),point(ic)-point(ia)))
            let facing=abs(vdot(normal,light))
            let shade=0.32+0.68*min(1,facing)
            func channel(_ v: Float) -> UInt8 { UInt8(max(0,min(255,255*pow(max(0,v*shade),1/2.2)))) }
            let red=channel(base[0]), green=channel(base[1]), blue=channel(base[2])
            let inv=1/area
            for y in y0...y1 {
                let yy=Float(y)+0.5
                for x in x0...x1 {
                    let xx=Float(x)+0.5
                    let wb=((xx-a.x)*(c.y-a.y)-(yy-a.y)*(c.x-a.x))*inv
                    let wc=((b.x-a.x)*(yy-a.y)-(b.y-a.y)*(xx-a.x))*inv
                    let wa=1-wb-wc
                    if wa < -0.00001 || wb < -0.00001 || wc < -0.00001 { continue }
                    let z=wa*a.z+wb*b.z+wc*c.z, k=y*width+x
                    if z > depth[k] {
                        depth[k]=z
                        let j=k*4
                        pixels[j]=red; pixels[j+1]=green; pixels[j+2]=blue
                    }
                }
            }
        }
    }
    guard let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:height,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
            bytesPerRow:width*4,bitsPerPixel:32), let dest=bitmap.bitmapData else {
        throw Failure("Could not create image.")
    }
    pixels.withUnsafeBufferPointer { buf in
        if let src=buf.baseAddress { dest.update(from:src,count:pixels.count) }
    }
    guard let png=bitmap.representation(using:.png,properties:[:]) else { throw Failure("Could not encode PNG.") }
    return png
}

@MainActor struct PreviewSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var meshes: [Mesh]=[]
    @State private var image: NSImage?
    @State private var azimuth=45.0
    @State private var elevation=28.0
    @State private var busy=true
    @State private var status="Loading…"
    @State private var generation=0
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(url.lastPathComponent).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ZStack {
                RoundedRectangle(cornerRadius:10).fill(Color.secondary.opacity(0.12))
                if let image=image {
                    Image(nsImage:image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:10))
                }
                if busy { ProgressView().controlSize(.large) }
            }.frame(minWidth:560,idealWidth:740,minHeight:360,idealHeight:500)
            HStack {
                Text("Azimuth").frame(width:90,alignment:.leading)
                Slider(value:$azimuth,in:0...360,step:1,onEditingChanged:{ editing in if !editing { redraw() } })
                Text("\(Int(azimuth))°").monospacedDigit().frame(width:45)
            }
            HStack {
                Text("Elevation").frame(width:90,alignment:.leading)
                Slider(value:$elevation,in: -85...85,step:1,onEditingChanged:{ editing in if !editing { redraw() } })
                Text("\(Int(elevation))°").monospacedDigit().frame(width:45)
            }
            HStack {
                Text(status).font(.system(size:15)).foregroundStyle(.secondary)
                Spacer()
                Button("Refresh") { redraw() }.disabled(busy || meshes.isEmpty)
                Button("Save PDF…") { savePNG(asPDF:true) }.disabled(busy || meshes.isEmpty)
                Button("Save PNG…") { savePNG() }.disabled(busy || meshes.isEmpty)
            }
        }.font(.system(size:16)).controlSize(.large).padding(24).frame(minWidth:740,minHeight:580)
        .onAppear { load() }
    }
    private func load() {
        busy=true
        Task {
            do {
                let loaded=try await Task.detached(priority:.userInitiated) {
                    try Reader(d:Array(Data(contentsOf:url))).read()
                }.value
                meshes=loaded.0
                status="\(meshes.count) meshes · \(loaded.1) skipped"
                redraw()
            } catch { status=String(describing:error); busy=false }
        }
    }
    private func redraw() {
        guard !meshes.isEmpty else { return }
        generation += 1
        let token=generation, data=meshes, az=azimuth, el=elevation
        busy=true
        Task {
            do {
                let png=try await Task.detached(priority:.userInitiated) {
                    try renderPreview(data,azimuth:az,elevation:el)
                }.value
                if token==generation { image=NSImage(data:png); busy=false }
            } catch {
                if token==generation { status=String(describing:error); busy=false }
            }
        }
    }
    private func savePNG(asPDF:Bool=false) {
        let panel=NSSavePanel()
        panel.allowedContentTypes=[asPDF ? .pdf : .png]
        panel.nameFieldStringValue=url.deletingPathExtension().lastPathComponent+(asPDF ? ".pdf" : ".png")
        guard panel.runModal() == .OK, let target=panel.url else { return }
        let data=meshes, az=azimuth, el=elevation
        busy=true
        Task {
            do {
                let png=try await Task.detached(priority:.userInitiated) {
                    try renderPreview(data,azimuth:az,elevation:el,width:1600,height:1200)
                }.value
                try (asPDF ? previewPDF(png) : png).write(to:target,options:.atomic)
                status=asPDF ? "PDF saved" : "PNG saved · 1600 × 1200"; busy=false
            } catch { status=String(describing:error); busy=false }
        }
    }
}
