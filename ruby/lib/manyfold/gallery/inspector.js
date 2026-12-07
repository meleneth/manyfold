// Preview edits can be committed through the local, AST-validated source editor.
export function playbackControls(rig,state,initialClip=null) {
  const root=document.createElement("fieldset");
  root.className="inspector";
  const select=document.createElement("select");
  select.setAttribute("aria-label","Animation clip");
  select.append(new Option("Rest pose",""),...rig.clips.map((c,i)=>new Option(c.name,String(i))));
  const play=document.createElement("button");play.type="button";play.textContent="Play";
  const slider=document.createElement("input");slider.type="range";slider.min=0;slider.max=0;slider.step=1;slider.value=0;slider.disabled=true;
  slider.setAttribute("aria-label","Animation time in milliseconds");
  const time=document.createElement("output");
  state.paused=true;state.time=0;
  state.onTime=t=>{if(!state.paused)slider.value=t;time.textContent=Math.round(t)+" ms";};
  function choose(autoplay){state.clip=select.value===""?null:rig.clips[Number(select.value)];state.paused=!state.clip||!autoplay;state.time=0;state.start=performance.now();slider.value=0;slider.max=state.clip?.duration??0;slider.disabled=!state.clip;play.textContent=state.paused?"Play":"Pause";}
  select.onchange=()=>choose(true);
  slider.oninput=()=>{state.paused=true;state.time=Number(slider.value);play.textContent="Play";};
  play.onclick=()=>{if(!state.clip)return;if(state.paused){if(state.time>=state.clip.duration)state.time=0;state.start=performance.now()-state.time/state.clip.rate;state.paused=false;}else{state.time=Number(slider.value);state.paused=true;}play.textContent=state.paused?"Play":"Pause";};
  const step=d=>{state.paused=true;state.time=Math.max(0,Math.min(state.clip?.duration??0,Number(slider.value)+d*1000/60));slider.value=state.time;play.textContent="Play";};
  const back=document.createElement("button"),next=document.createElement("button");
  back.type=next.type="button";back.textContent="− frame";next.textContent="+ frame";back.onclick=()=>step(-1);next.onclick=()=>step(1);
  const repeatLabel=document.createElement("label"),repeat=document.createElement("input");repeat.type="checkbox";repeat.checked=!!state.repeat;repeat.onchange=()=>{state.repeat=repeat.checked;};repeatLabel.append(repeat,"Repeat preview");
  root.append(select,play,back,next,slider,time,repeatLabel);
  if(initialClip){select.value=String(rig.clips.indexOf(initialClip));choose(true);}
  return root;
}
export function partControls(asset,rig,state) {
  const root=document.createElement("fieldset");root.className="inspector";
  const parts=asset.model.parts;
  state.hidden=new Set();state.edits=new Map();state.axes=false;
  const select=document.createElement("select");select.setAttribute("aria-label","Model part");
  select.append(...parts.map(([name])=>new Option(name,name)));
  const fields=document.createElement("div"), source=document.createElement("p"), snippet=document.createElement("textarea");
  snippet.readOnly=true;snippet.rows=5;snippet.setAttribute("aria-label","Ruby DSL attachment values");
  const check=(text,fn)=>{const label=document.createElement("label"),input=document.createElement("input");input.type="checkbox";input.onchange=()=>fn(input.checked);label.append(input,text);return label;};
  const axes=check("Show joint and socket axes",v=>state.axes=v);
  const isolate=check("Isolate selected part",v=>state.isolate=v);
  const hidden=check("Hide selected part",v=>v?state.hidden.add(select.value):state.hidden.delete(select.value));
  const reset=document.createElement("button");reset.type="button";reset.textContent="Reset preview edits";
  const save=document.createElement("button");save.type="button";save.textContent="Save to Ruby DSL";
  const result=document.createElement("p");result.setAttribute("role","status");
  function update(){
    const name=select.value, original=parts.find(([n])=>n===name)?.[1];if(!original)return;
    state.selected=name;fields.replaceChildren();hidden.querySelector("input").checked=state.hidden.has(name);
    const p=state.edits.get(name)??{attach_to:original.attach_to??null,space:original.space??"model",offset:structuredClone(original.offset??{})};
    const loc=asset.part_sources?.[name];source.textContent=loc?.path?loc.path+":"+loc.line+(loc.editable?" (working source)":" (locked source)"):"Declaration location unavailable";
    save.disabled=!loc?.editable||!state.edits.has(name);
    function change(){state.edits.set(name,p);save.disabled=!loc?.editable;showSnippet();}
    save.onclick=async()=>{
      save.disabled=true;result.textContent="Validating source edit…";
      try{const response=await fetch("/api/attachment",{method:"POST",headers:{"Content-Type":"application/json","X-Manyfold-Edit":"1"},body:JSON.stringify({model:asset.id,part:name,digest:loc.digest,...p})});const reply=await response.json();if(!response.ok)throw Error(reply.error);result.textContent="Saved. Reloading cooked gallery.";sessionStorage.setItem("manyfold-selection",asset.id);location.reload();}catch(e){result.textContent=e.message;save.disabled=false;}
    };
    function showSnippet(){
      const vector=v=>"["+v.join(", ")+"]";
      snippet.value="attach_to: "+(p.attach_to?":"+p.attach_to:"nil")+", space: :"+p.space+", offset: { "+["translation","rotation","scale"].map(k=>k+": "+vector(p.offset[k]??(k==="scale"?[1,1,1]:[0,0,0]))).join(", ")+" }";
    }
    if(rig){
      const target=document.createElement("select");target.setAttribute("aria-label","Attachment target");target.append(new Option("None",""),...Object.keys({...rig.joints,...rig.sockets}).map(n=>new Option(n,n)));target.value=p.attach_to??"";target.onchange=()=>{p.attach_to=target.value||null;change();};
      const space=document.createElement("select");space.setAttribute("aria-label","Attachment space");space.append(new Option("Model space","model"),new Option("Socket space","socket"));space.value=p.space;space.onchange=()=>{p.space=space.value;change();};fields.append(target,space);
      for(const key of ["translation","rotation","scale"]){
        const group=document.createElement("label");group.textContent=key;
        const row=document.createElement("div");row.className="vector";
        const values=p.offset[key]??(key==="scale"?[1,1,1]:[0,0,0]);
        for(let i=0;i<3;i++){const input=document.createElement("input");input.type="number";input.step=key==="rotation"?"1":"0.01";if(key==="scale"){input.min="0.000001";input.max="1000000";}input.value=values[i];input.setAttribute("aria-label",key+" "+"XYZ"[i]);input.oninput=()=>{if(input.value!==""&&input.validity.valid&&Number.isFinite(Number(input.value))){values[i]=Number(input.value);p.offset[key]=values;change();}};row.append(input);}group.append(row);fields.append(group);
      }
    }
    showSnippet();
  }
  select.onchange=update;reset.onclick=()=>{state.edits.delete(select.value);update();};
  root.append(select,source,axes,isolate,hidden,fields,reset,save,result,snippet);update();return root;
}
export function axisOverlay(canvas,state){
  const wrap=document.createElement("div");wrap.className="preview-wrap";canvas.replaceWith(wrap);wrap.append(canvas);
  const overlay=document.createElement("canvas");overlay.className="axes-overlay";wrap.append(overlay);
  state.overlay=axes=>{
    const w=canvas.width,h=canvas.height;if(overlay.width!==w||overlay.height!==h){overlay.width=w;overlay.height=h;}
    const ctx=overlay.getContext("2d");ctx.clearRect(0,0,w,h);const xy=p=>[(p[0]+1)*w/2,(1-p[1])*h/2];
    ctx.font=Math.max(10,w/55)+"px sans-serif";ctx.lineWidth=Math.max(1,w/400);
    for(const a of axes){const [x,y]=xy(a.origin);a.ends.forEach((p,i)=>{ctx.strokeStyle=["#ff5555","#55ff77","#5599ff"][i];ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(...xy(p));ctx.stroke();});ctx.fillStyle="#fff";ctx.fillText(a.name,x+3,y-3);}
  };
}
