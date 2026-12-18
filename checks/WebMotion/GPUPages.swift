import Foundation

// Pages for the ladder checks (docs/plans/2026-12-18-code-shots.md, section 8): they name their methods and draw one flat
// colour per frame, a different one per method, so a decoded frame says which method drew it and at which t. WebGPU draws
// on an OffscreenCanvas and copies into a 2D canvas (the pattern the guide teaches); WebGL2 clears its own canvas; 2D fills.

enum GPUPages {
    /// The tag every ladder page carries.
    static let tag = #"<meta name="skycut-methods" content="webgpu webgl2 2d">"#

    /// The page with the tag after its doctype (or first).
    static func tagged(_ html: String, methods: String = "webgpu 2d") -> String {
        let meta = "<meta name=\"skycut-methods\" content=\"\(methods)\">"
        let doctype = "<!doctype html>"
        if html.lowercased().hasPrefix(doctype) { return doctype + meta + html.dropFirst(doctype.count) }
        return meta + html
    }

    /// WebGPU frames are (r: t, g: 0, b: 1) at `alpha`; WebGL2 frames (r: 0, g: 1, b: t); 2D frames (r: 1, g: t, b: 0).
    /// `awaitsWork`: the page awaits its own GPU work before copying; without it the clock's await of every queue is what holds.
    /// `copiesWhenDone`: the page copies only in its own completion callback and returns at once: nothing but the clock's wait for
    /// every queue puts the copy before the capture.
    /// `moments`: a `window.motion.moments` expression, if any.
    static func ladder(alpha: Double = 1, awaitsWork: Bool = true, copiesWhenDone: Bool = false, moments: String? = nil) -> String {
        let copy = "const bitmap = offscreen.transferToImageBitmap(); ctx.drawImage(bitmap, 0, 0); bitmap.close();"
        let afterSubmit = copiesWhenDone ? "device.queue.onSubmittedWorkDone().then(() => { \(copy) });"
            : (awaitsWork ? "await device.queue.onSubmittedWorkDone();\n" : "") + copy
        return """
        <!doctype html><html><head>\(tag)<style>html,body{margin:0;background:transparent;overflow:hidden}
        canvas{position:absolute;left:0;top:0;width:100%;height:100%}</style></head><body>
        <canvas id="flat"></canvas><canvas id="gl"></canvas><script>
        const W = MOTION_RENDER.pixelWidth, H = MOTION_RENDER.pixelHeight, A = \(alpha);
        const flat = document.getElementById('flat'), glCanvas = document.getElementById('gl');
        flat.width = W; flat.height = H; glCanvas.width = W; glCanvas.height = H;
        const ctx = flat.getContext('2d');
        let device, offscreen, gpu, gl;
        window.motion = {
          \(moments.map { "moments: \($0)," } ?? "")
          ready: (async () => {
            if (MOTION_RENDER.method === 'webgpu') {
              const adapter = await navigator.gpu.requestAdapter();
              device = await adapter.requestDevice();
              offscreen = new OffscreenCanvas(W, H);
              gpu = offscreen.getContext('webgpu');
              gpu.configure({ device, format: navigator.gpu.getPreferredCanvasFormat(), alphaMode: 'premultiplied' });
            } else if (MOTION_RENDER.method === 'webgl2') {
              gl = glCanvas.getContext('webgl2', { preserveDrawingBuffer: true, premultipliedAlpha: true });
            }
          })(),
          async frame(t) {
            ctx.clearRect(0, 0, W, H);
            if (MOTION_RENDER.method === 'webgpu') {
              const encoder = device.createCommandEncoder();
              const pass = encoder.beginRenderPass({ colorAttachments: [{ view: gpu.getCurrentTexture().createView(), loadOp: 'clear',
                storeOp: 'store', clearValue: { r: t * A, g: 0, b: A, a: A } }] });
              pass.end();
              device.queue.submit([encoder.finish()]);
              \(afterSubmit)
            } else if (MOTION_RENDER.method === 'webgl2') {
              gl.clearColor(0, 1, t, 1);
              gl.clear(gl.COLOR_BUFFER_BIT);
            } else {
              ctx.fillStyle = 'rgb(255,' + Math.round(t * 255) + ',0)';
              ctx.fillRect(0, 0, W, H);
            }
          },
        };
        </script></body></html>
        """
    }

    /// Asks a visible canvas for a WebGPU context (its frames would be captured a frame late): a page error.
    static let visibleCanvas = """
        <!doctype html><html><head>\(tag)</head><body style="margin:0;background:transparent"><canvas id="c"></canvas><script>
        const context = document.getElementById('c').getContext('webgpu');
        window.motion = { frame() {} };
        </script></body></html>
        """

    /// A WebGPU page that makes and destroys its own device every frame: its own mistake, a page error.
    static let destroysItsDevice = """
        <!doctype html><html><head>\(tag)</head><body style="margin:0;background:transparent"><canvas id="c"></canvas><script>
        const ctx = document.getElementById('c').getContext('2d');
        window.motion = { async frame(t) {
          const device = await (await navigator.gpu.requestAdapter()).requestDevice();
          ctx.fillStyle = '#123'; ctx.fillRect(0, 0, 10, 10);
          device.destroy();
          await device.lost;
        } };
        </script></body></html>
        """

    /// A visible canvas handed to an OffscreenCanvas and asked for WebGPU there: a page error, as on the canvas itself.
    static let transferredCanvas = """
        <!doctype html><html><head>\(tag)</head><body style="margin:0;background:transparent"><canvas id="c"></canvas><script>
        const context = document.getElementById('c').transferControlToOffscreen().getContext('webgpu');
        window.motion = { frame() {} };
        </script></body></html>
        """

    /// A WebGL2 page that loses its own context: its own mistake, a page error.
    static let losesItsContext = """
        <!doctype html><html><head>\(tag)</head><body style="margin:0;background:transparent"><canvas id="c"></canvas><script>
        const gl = document.getElementById('c').getContext('webgl2');
        const lost = new Promise((resolve) => gl.canvas.addEventListener('webglcontextlost', resolve, { once: true }));
        window.motion = { async frame(t) {
          if (t > 0) { gl.getExtension('WEBGL_lose_context').loseContext(); await lost; }
          gl.clearColor(0, 1, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
        } };
        </script></body></html>
        """

    /// No tag: throws if it is told a method (it must see exactly what every page always saw).
    static let untagged = """
        <!doctype html><html><body style="margin:0;background:#123"><script>
        window.motion = { frame() { if ('method' in MOTION_RENDER) throw new Error('an untagged page was told a method'); } };
        </script></body></html>
        """
}
