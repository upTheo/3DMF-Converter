import Foundation
import CoreGraphics
import ImageIO

func previewPDF(_ png: Data) throws -> Data {
    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw NSError(domain:"Studio3DMF",code:1,userInfo:[NSLocalizedDescriptionKey:"Invalid image"])
    }
    let output = NSMutableData()
    var box = CGRect(x:0,y:0,width:960,height:720)
    guard let consumer = CGDataConsumer(data:output as CFMutableData),
          let context = CGContext(consumer:consumer,mediaBox:&box,nil) else {
        throw NSError(domain:"Studio3DMF",code:2,userInfo:[NSLocalizedDescriptionKey:"Could not create PDF"])
    }
    context.beginPDFPage(nil)
    context.draw(image,in:box)
    context.endPDFPage()
    context.closePDF()
    return output as Data
}

private func htmlEscape(_ value:String) -> String {
    value.replacingOccurrences(of:"&",with:"&amp;")
        .replacingOccurrences(of:"<",with:"&lt;")
        .replacingOccurrences(of:">",with:"&gt;")
        .replacingOccurrences(of:"\"",with:"&quot;")
        .replacingOccurrences(of:"'",with:"&#39;")
}

func writeGallery(_ files:[URL], to target:URL, progress:((Int,Int)->Void)? = nil) throws -> String {
    let temp = target.deletingLastPathComponent().appendingPathComponent(".studio-gallery-\(UUID().uuidString).tmp")
    guard FileManager.default.createFile(atPath:temp.path,contents:nil) else {
        throw NSError(domain:"Studio3DMF",code:3,userInfo:[NSLocalizedDescriptionKey:"Could not write file"])
    }
    defer { try? FileManager.default.removeItem(at:temp) }
    let handle = try FileHandle(forWritingTo:temp)
    defer { try? handle.close() }
    func append(_ s:String) throws { try handle.write(contentsOf:Data(s.utf8)) }
    try append("""
    <!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>3DMF Converter Gallery</title><style>
    *{box-sizing:border-box}body{margin:0;background:#171b22;color:#edf0f5;font:18px system-ui,sans-serif}header{position:sticky;top:0;background:#222832;padding:18px 24px;z-index:1}h1{margin:0 0 10px;font-size:24px}input{padding:9px 12px;border-radius:8px;border:1px solid #667;background:#171b22;color:white;width:min(100%,360px)}main{display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:16px;padding:20px}article{background:#262d38;border-radius:12px;overflow:hidden}article[hidden]{display:none}button{cursor:pointer}article button{display:block;width:100%;padding:0;border:0;background:#303947;color:inherit}article img{width:100%;display:block;aspect-ratio:4/3;object-fit:contain}h2{font-size:17px;margin:12px;overflow-wrap:anywhere}small{display:block;color:#aeb8c8;margin:12px}dialog{background:#222832;color:white;border:0;border-radius:12px;max-width:94vw;max-height:94vh;padding:16px}dialog::backdrop{background:#000b}dialog img{display:block;max-width:85vw;max-height:75vh}dialog button{float:right}footer{padding:12px 24px;color:#aeb8c8}
    </style></head><body><header><h1>3DMF Converter Gallery</h1><input id="search" type="search" placeholder="Filter by name" aria-label="Filter by name"> <span id="count"></span></header><main>
    """)
    var success=0
    for (index,file) in files.enumerated() {
        let name=htmlEscape(file.lastPathComponent)
        do {
            let (meshes,_) = try Reader(d:Array(Data(contentsOf:file))).read()
            let png=try renderPreview(meshes,width:640,height:480)
            let encoded=png.base64EncodedString()
            try append("<article><button type=\"button\" aria-label=\"Enlarge \(name)\"><img loading=\"lazy\" alt=\"\(name)\" src=\"data:image/png;base64,\(encoded)\"></button><h2>\(name)</h2><small>\(meshes.count) meshes</small></article>")
            success += 1
        } catch {
            try append("<article><h2>\(name)</h2><small>Preview unavailable : \(htmlEscape(String(describing:error)))</small></article>")
        }
        progress?(index+1,files.count)
    }
    try append("""
    </main><dialog id="light"><button id="close" type="button">Close</button><p id="caption"></p><img id="large" alt=""></dialog><footer>Standalone gallery · 3DMF Converter</footer>
    <script>
    const cards=[...document.querySelectorAll('article')], search=document.querySelector('#search'), count=document.querySelector('#count'), dialog=document.querySelector('#light');
    function filter(){let n=0;for(const c of cards){c.hidden=!c.querySelector('h2').textContent.toLocaleLowerCase().includes(search.value.toLocaleLowerCase());if(!c.hidden)n++}count.textContent=n+' / '+cards.length}
    search.addEventListener('input',filter);filter();
    for(const c of cards){const b=c.querySelector('button');if(b)b.onclick=()=>{const img=b.querySelector('img');document.querySelector('#large').src=img.src;document.querySelector('#large').alt=img.alt;document.querySelector('#caption').textContent=c.querySelector('h2').textContent;dialog.showModal()}}
    document.querySelector('#close').onclick=()=>dialog.close();dialog.addEventListener('click',e=>{if(e.target===dialog)dialog.close()});
    </script></body></html>
    """)
    try handle.close()
    let data=try Data(contentsOf:temp)
    try data.write(to:target,options:.atomic)
    return "\(success) previews out of \(files.count)"
}
