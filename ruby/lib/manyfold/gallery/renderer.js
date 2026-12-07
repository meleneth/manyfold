import {pose, attachment, point, inverse, trs, socketMatrix} from "./pose.js";
// Render directly from the cooked MFDB payload, not source artwork.
export function decodeBundle(buffer) {
  const view = new DataView(buffer);
  if (buffer.byteLength < 16 || view.getUint32(0, false) !== 0x4d464442 || view.getUint32(4, true) !== 1)
    throw Error("Invalid MFDB header");
  const length = Number(view.getBigUint64(8, true)), start = 16 + length;
  if (!Number.isSafeInteger(start) || start > buffer.byteLength) throw Error("Invalid MFDB manifest length");
  const manifest = JSON.parse(new TextDecoder().decode(new Uint8Array(buffer, 16, length)));
  const assets = new Map(manifest.assets.map(a => [a.id, a]));
  function bytes(id, format) {
    const a = assets.get(id)?.artifact;
    if (!a || a.format !== format) throw Error("Missing " + format + ": " + id);
    if (!Number.isSafeInteger(a.offset) || !Number.isSafeInteger(a.size) || a.offset < 0 || a.size < 0 ||
        a.offset + a.size > buffer.byteLength - start) throw Error("Invalid payload: " + id);
    return new Uint8Array(buffer, start + a.offset, a.size);
  }
  function mesh(id) {
    const b = bytes(id, "mesh_f32le_p3_uv2_n3");
    if (!b.length || b.length % 96) throw Error("Invalid mesh: " + id);
    const d = new DataView(b.buffer, b.byteOffset, b.byteLength);
    return Float32Array.from({length: b.length / 4}, (_, i) => d.getFloat32(i * 4, true));
  }
  function texture(id) {
    const b = bytes(id, "rgba8");
    if (b.length < 8) throw Error("Invalid texture: " + id);
    const d = new DataView(b.buffer, b.byteOffset, b.byteLength), w = d.getUint32(0,true), h = d.getUint32(4,true);
    if (!w || !h || w * h * 4 !== b.length - 8) throw Error("Invalid texture dimensions: " + id);
    return {w,h,pixels:b.subarray(8)};
  }
  return {assets,mesh,texture};
}
export function modelParts(bundle, asset) {
  if (asset.kind === "mesh") return [{mesh:asset.id, name:asset.id}];
  if (!asset.model) throw Error("No model declaration");
  return asset.model.parts.map(([name, part]) => {
    if (!part.mesh) throw Error("Part has no cooked mesh: " + name);
    return {...part,name};
  });
}
export function previewTexture(canvas, image) {
  canvas.width = image.w; canvas.height = image.h;
  canvas.getContext("2d").putImageData(new ImageData(new Uint8ClampedArray(image.pixels),image.w,image.h),0,0);
}
export function previewModel(canvas, bundle, asset, rig, playback = {}) {
  const bind=rig?pose(rig,null,0):null;
  const matrix=(part,current)=>{
    const edited=playback.edits?.get(part.name);
    const p=edited?{...part,...edited}:part;
    return rig?attachment(rig,bind,current,p):trs(p.at,undefined,p.size);
  };
  const gl = canvas.getContext("webgl2", {alpha:false, antialias:true});
  if (!gl) throw Error("WebGL 2 unavailable");
  const buffers=[], textures=[];
  let program, vs, fs, disposed=false, frame=0, yaw=.65, pitch=.25, zoom=1, drag=null;
  const shader=(kind,src)=>{const s=gl.createShader(kind);gl.shaderSource(s,src);gl.compileShader(s);
    if(!gl.getShaderParameter(s,gl.COMPILE_STATUS)){const e=gl.getShaderInfoLog(s);gl.deleteShader(s);throw Error(e);}return s;};
  const dispose=()=>{if(disposed)return;disposed=true;cancelAnimationFrame(frame);
    buffers.forEach(b=>gl.deleteBuffer(b));textures.forEach(t=>gl.deleteTexture(t));
    if(program)gl.deleteProgram(program);if(vs)gl.deleteShader(vs);if(fs)gl.deleteShader(fs);
    canvas.onpointerdown=canvas.onpointermove=canvas.onpointerup=canvas.onpointercancel=canvas.onwheel=null;};
  try {
    vs=shader(gl.VERTEX_SHADER,`#version 300 es
      layout(location=0) in vec3 pos;layout(location=1) in vec2 uv;layout(location=2) in vec3 norm;
      uniform mat3 rotation;uniform mat4 model;uniform mat3 normalMatrix;uniform vec3 center;uniform vec2 extent;uniform float depth;
      out vec2 tex;out vec3 normal;
      void main(){vec3 p=rotation*((model*vec4(pos,1.0)).xyz-center);gl_Position=vec4(p.xy/extent,-p.z/depth,1.0);tex=uv;normal=normalMatrix*norm;}`);
    fs=shader(gl.FRAGMENT_SHADER,`#version 300 es
      precision highp float;in vec2 tex;in vec3 normal;uniform sampler2D image;uniform vec3 tint;uniform bool textured;out vec4 color;
      void main(){vec4 t=texture(image,tex);float diffuse=max(dot(normalize(normal),normalize(vec3(-0.4,0.85,-0.35))),0.0);
      float aa=clamp(fwidth(diffuse)*0.5,0.001,0.04);
      float light=textured?0.58+0.22*smoothstep(0.30-aa,0.30+aa,diffuse)+0.20*smoothstep(0.68-aa,0.68+aa,diffuse):0.53+0.47*diffuse;
      color=vec4(t.rgb*tint*light,1.0);}`);
    program=gl.createProgram();gl.attachShader(program,vs);gl.attachShader(program,fs);gl.linkProgram(program);
    if(!gl.getProgramParameter(program,gl.LINK_STATUS))throw Error(gl.getProgramInfoLog(program));
    gl.useProgram(program);
    const u=Object.fromEntries(["rotation","model","normalMatrix","center","extent","depth","image","tint","textured"].map(k=>[k,gl.getUniformLocation(program,k)]));
    const lo=[Infinity,Infinity,Infinity], hi=[-Infinity,-Infinity,-Infinity];
    const parts=modelParts(bundle,asset).map(part=>{
      const vertices=bundle.mesh(part.mesh), rest=matrix(part,bind);
      for(let i=0;i<vertices.length;i+=8){
        const p=point(rest,vertices.subarray(i,i+3));
        for(let j=0;j<3;j++){lo[j]=Math.min(lo[j],p[j]);hi[j]=Math.max(hi[j],p[j]);}
        vertices[i+3]*=part.repeat??1;vertices[i+4]=1-vertices[i+4]*(part.repeat??1);
      }
      const b=gl.createBuffer();buffers.push(b);gl.bindBuffer(gl.ARRAY_BUFFER,b);gl.bufferData(gl.ARRAY_BUFFER,vertices,gl.STATIC_DRAW);
      const t=gl.createTexture();textures.push(t);gl.bindTexture(gl.TEXTURE_2D,t);
      const image=part.texture?bundle.texture(part.texture):{w:1,h:1,pixels:new Uint8Array([255,255,255,255])};
      gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,image.w,image.h,0,gl.RGBA,gl.UNSIGNED_BYTE,image.pixels);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.LINEAR);
      return {b,t,part,count:vertices.length/8,tint:part.tint??[1,1,1]};
    });
    if(!parts.length)throw Error("Empty model");
    const center=lo.map((x,i)=>(x+hi[i])/2), radius=Math.max(.001,Math.hypot(...hi.map((x,i)=>(x-lo[i])/2)));
    gl.uniform3fv(u.center,center);gl.uniform1f(u.depth,radius*2);gl.uniform1i(u.image,0);
    gl.enable(gl.DEPTH_TEST);gl.clearColor(.10,.12,.15,1);
    function draw(){
      if(disposed)return;
      const w=Math.max(1,Math.round(canvas.clientWidth*devicePixelRatio)),h=Math.max(1,Math.round(canvas.clientHeight*devicePixelRatio));
      if(canvas.width!==w||canvas.height!==h){canvas.width=w;canvas.height=h;}
      gl.viewport(0,0,w,h);gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
      const c=Math.cos(yaw),s=Math.sin(yaw),a=Math.cos(pitch),b=Math.sin(pitch);
      gl.uniformMatrix3fv(u.rotation,false,[c,b*s,-a*s,0,a,b,s,-b*c,a*c]);
      const r=radius*1.12/zoom;gl.uniform2f(u.extent,r*Math.max(1,w/h),r*Math.max(1,h/w));
      const clip=playback.clip;const elapsed=Math.max(0,(performance.now()-(playback.start??performance.now())))* (clip?.rate??1);
      const time=clip?(playback.paused?Math.min(playback.time??0,clip.duration):(clip.loop||playback.repeat)?elapsed%clip.duration:Math.min(elapsed,clip.duration)):0;
      playback.onTime?.(time);
      const current=rig?pose(rig,clip,time):null;
      for(const p of parts){if(playback.hidden?.has(p.part.name)||(playback.isolate&&playback.selected!==p.part.name))continue;
        const m=matrix(p.part,current),inv=inverse(m);
        gl.uniformMatrix4fv(u.model,false,m);
        const n=[inv[0],inv[4],inv[8],inv[1],inv[5],inv[9],inv[2],inv[6],inv[10]];
        // Fairlanes rotates lighting with gallery yaw, not camera pitch.
        const rotated=Array.from({length:9},(_,i)=>{const k=i-i%3;return i%3===0?c*n[k]+s*n[k+2]:i%3===1?n[k+1]:-s*n[k]+c*n[k+2];});
        gl.uniformMatrix3fv(u.normalMatrix,false,rotated);gl.uniform1i(u.textured,!!p.part.texture);
        gl.bindBuffer(gl.ARRAY_BUFFER,p.b);
        for(const [i,n,offset] of [[0,3,0],[1,2,12],[2,3,20]]){gl.enableVertexAttribArray(i);gl.vertexAttribPointer(i,n,gl.FLOAT,false,32,offset);}
        gl.bindTexture(gl.TEXTURE_2D,p.t);gl.uniform3fv(u.tint,p.tint);gl.drawArrays(gl.TRIANGLES,0,p.count);}
      if(playback.overlay){
        const project=p=>{const [x,y,z]=p.map((v,i)=>v-center[i]);return [(c*x+s*z)/(r*Math.max(1,w/h)),(b*s*x+a*y-b*c*z)/(r*Math.max(1,h/w))];};
        const axes=[];
        if(rig&&current&&playback.axes){
          for(const [name,m] of Object.entries(current))axes.push({name,m});
          for(const name of Object.keys(rig.sockets))axes.push({name,m:socketMatrix(rig,current,name)});
        }
        const selected=parts.find(p=>p.part.name===playback.selected);
        if(selected&&playback.axes)axes.push({name:selected.part.name,m:matrix(selected.part,current)});
        playback.overlay(axes.map(({name,m})=>({name,origin:project(point(m,[0,0,0])),ends:[0,1,2].map(i=>project(point(m,[0,1,2].map(j=>i===j?radius*.12:0))))})));
      }
      frame=requestAnimationFrame(draw);
    }
    canvas.onpointerdown=e=>{drag=[e.clientX,e.clientY];canvas.setPointerCapture(e.pointerId);};
    canvas.onpointermove=e=>{if(drag){yaw+=(e.clientX-drag[0])*.01;pitch=Math.max(-1.5,Math.min(1.5,pitch+(e.clientY-drag[1])*.01));drag=[e.clientX,e.clientY];}};
    canvas.onpointerup=canvas.onpointercancel=()=>{drag=null;};
    canvas.onwheel=e=>{e.preventDefault();zoom=Math.max(.25,Math.min(8,zoom*Math.exp(-e.deltaY*.001)));};
    draw();return dispose;
  } catch(e){dispose();throw e;}
}
