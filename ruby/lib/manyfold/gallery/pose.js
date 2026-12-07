// Column-major affine transforms; same attachment order as Fairlanes.
export const identity = () => [1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1];
export function mul(a,b) {
  return Array.from({length:16},(_,i)=>{const c=i>>2,r=i%4;return [0,1,2,3].reduce((s,k)=>s+a[k*4+r]*b[c*4+k],0);});
}
export function inverse(m) {
  const a=Array.from({length:4},(_,r)=>[...Array.from({length:4},(_,c)=>m[c*4+r]),...Array.from({length:4},(_,c)=>+(r===c))]);
  for(let c=0;c<4;c++){let p=c;for(let r=c+1;r<4;r++)if(Math.abs(a[r][c])>Math.abs(a[p][c]))p=r;
    if(Math.abs(a[p][c])<1e-15)throw Error("Singular attachment transform");
    [a[c],a[p]]=[a[p],a[c]];const d=a[c][c];a[c]=a[c].map(x=>x/d);
    for(let r=0;r<4;r++)if(r!==c){const k=a[r][c];a[r]=a[r].map((x,i)=>x-k*a[c][i]);}}
  return Array.from({length:16},(_,i)=>a[i%4][4+(i>>2)]);
}
export function quat(e=[0,0,0]) {
  const [x,y,z]=e.map(a=>a*Math.PI/360),sx=Math.sin(x),cx=Math.cos(x),sy=Math.sin(y),cy=Math.cos(y),sz=Math.sin(z),cz=Math.cos(z);
  return [sx*cy*cz-cx*sy*sz,cx*sy*cz+sx*cy*sz,cx*cy*sz-sx*sy*cz,cx*cy*cz+sx*sy*sz];
}
export function trs(t=[0,0,0],q=[0,0,0,1],s=[1,1,1]) {
  const [x,y,z,w]=q;
  return [(1-2*y*y-2*z*z)*s[0],(2*x*y+2*z*w)*s[0],(2*x*z-2*y*w)*s[0],0,
    (2*x*y-2*z*w)*s[1],(1-2*x*x-2*z*z)*s[1],(2*y*z+2*x*w)*s[1],0,
    (2*x*z+2*y*w)*s[2],(2*y*z-2*x*w)*s[2],(1-2*x*x-2*y*y)*s[2],0,...t,1];
}
function transform(v={}){return trs(v.translation,quat(v.rotation),v.scale);}
function interpolate(keys,time,rotation=false) {
  let i=keys.findIndex(k=>k[0]>time);
  if(i<0)return keys.at(-1)[1];if(i===0)return keys[0][1];
  const [a,x]=keys[i-1],[b,y]=keys[i],f=(time-a)/(b-a);
  const sign=rotation&&x.reduce((s,v,j)=>s+v*y[j],0)<0?-1:1;
  const result=x.map((v,j)=>v+(sign*y[j]-v)*f);
  return rotation?result.map(v=>v/Math.hypot(...result)):result;
}
export function pose(rig,clip,time) {
  const result={};
  function joint(name){
    if(result[name])return result[name];
    const [parent,rest]=rig.joints[name];
    let local=transform(rest);
    if(clip){
      const keys=clip.channels[name];
      const [t,q,s]=keys.map((k,i)=>interpolate(k,time,i===1));
      if(clip.additive){
        const weight=clip.mask[name]??(Object.keys(clip.mask).length?0:1);
        const deltaQ=interpolate([[0,[0,0,0,1]],[1,q]],weight,true);
        const a=rest.translation.map((v,i)=>v+t[i]*weight),b=rest.scale.map((v,i)=>v*(1+(s[i]-1)*weight));
        local=mul(trs(a,quat(rest.rotation)),mul(trs(undefined,deltaQ),trs(undefined,undefined,b)));
      }else local=trs(t,q,s);
    }
    return result[name]=parent?mul(joint(parent),local):local;
  }
  Object.keys(rig.joints).forEach(joint);return result;
}
export function attachment(rig,bind,current,part){
  const mesh=trs(part.at,undefined,part.size);
  if(!part.attach_to)return mesh;
  const [joint,socket]=rig.sockets[part.attach_to]??[part.attach_to,{}];
  const local=transform(socket),offset=transform(part.offset??{});
  let binding=mul(local,offset);
  if(part.space!=="socket")binding=mul(mul(binding,inverse(local)),inverse(bind[joint]));
  return mul(mul(current[joint],binding),mesh);
}
export function point(m,p){return [0,1,2].map(r=>m[r]*p[0]+m[4+r]*p[1]+m[8+r]*p[2]+m[12+r]);}

export function socketMatrix(rig,current,name){const [joint,local]=rig.sockets[name]??[name,{}];return mul(current[joint],transform(local));}
