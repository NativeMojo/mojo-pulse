#include <metal_stdlib>
using namespace metal;
struct U { int scene, light, tone; float level; uint w,h,seed,spp; float yaw,pitch,dist,fov; float2 off; };
constant float PI=3.14159265;
static uint nxt(thread uint4&s){ s=s*1664525u+1013904223u; s.x+=s.y*s.w; s.y+=s.z*s.x; s.z+=s.x*s.y; s.w+=s.y*s.z; s^=s>>16u; s.x+=s.y*s.w; s.y+=s.z*s.x; s.z+=s.x*s.y; s.w+=s.y*s.z; return s.x; }
static float rnd(thread uint4&s){ return float(nxt(s)>>8)*(1.0/16777216.0); }
static float2 rot(float2 p,float a){ float c=cos(a),s=sin(a); return float2(c*p.x-s*p.y,s*p.x+c*p.y); }
static float cylX(float3 p,float r,float h,float rd){ float2 d=abs(float2(length(p.yz),p.x))-float2(r,h)+rd; return min(max(d.x,d.y),0.0)+length(max(d,0.0))-rd; }
static float cylZ(float3 p,float r,float h,float rd){ return cylX(p.zyx,r,h,rd); }
static float torusY(float3 p,float R,float r){ return length(float2(length(p.xz)-R,p.y))-r; }
static float smin(float a,float b,float k){ float h=max(k-abs(a-b),0.0)/k; return min(a,b)-h*h*k*.25; }
// Halo strands: thin threads that weave around a ring, like the ring in Settings.
static float strands(float3 p,float R,float A,float B,float n,float rad,int cnt){
    float a=atan2(p.z,p.x),r=length(p.xz),d=1e9;
    if(abs(r-R)>A+.25||abs(p.y)>B+.25) return max(max(abs(r-R)-A,abs(p.y)-B),.12);
    for(int k=0;k<cnt;k++){ float v=float(k)/float(cnt-1), f=v*2.6;
        float q=.30+.70*(.5-.5*cos(a*2.0+.35));
        float rr=R+A*q*sin(n*a+f+.5*sin(a*2.0+v*3.0)), y=B*q*cos((n-1.0)*a+f*1.5+v*1.2);
        d=min(d,(length(float2(r-rr,p.y-y))-rad*(k%4==1?1.9:.9))*.5); }
    return d; }
struct M{ float d; int m; };
static M un(M a,float d,int m){ if(d<a.d){a.d=d;a.m=m;} return a; }
// materials: 1 dark metal 2 bright metal 3 light (body) 4 threads 5 unlit 6 soft pearl 7 seam light 8 nodes
static float glass(float3 p,constant U&u){
    if(u.scene==0) return abs(cylX(p,.62,1.36,.16))-.022;
    if(u.scene==1) return abs(length(p)-.86)-.02;
    return 1e9; }
static M solid(float3 p,constant U&u){
    M r={1e9,0};
    if(u.scene==0){
        float x=abs(p.x);
        r=un(r,max(cylX(float3(x-1.36,p.yz),.665,.17,.06),-(abs(x-1.33)-.016+max(0.0,.645-length(p.yz)))),2);
        r=un(r,cylX(float3(x-1.33,p.yz),.648,.012,.004),7);
        r=un(r,cylX(p-float3(1.62,0,0),.27,.13,.05),2);
        float s=.282; float i=clamp(round(p.x/s),-3.5+.5-.5,3.0); i=clamp(floor(p.x/s)+.5,-3.5,3.5);
        for(int k=-1;k<=1;k+=1){ float j=clamp(i+float(k),-3.5,3.5); bool on=(j+4.5)/8.0<=u.level+.0626; r=un(r,cylX(p-float3(j*s,0,0),.44,.092,.05),on?3:5); }
        r=un(r,cylX(p,.07,1.25,.01),1);
        float3 q=p; q.xy=rot(q.xy,-.24); q.yz=rot(q.yz,-.02);
        r=un(r,strands(q-float3(0,-.12,0),1.74,.17,.22,4,.0105,6),4);
    } else if(u.scene==1){
        // a core of linked points inside the glass, five satellites on the ring outside
        const float g=1.618034; float3 v[6]={float3(0,1,g),float3(0,1,-g),float3(1,g,0),float3(1,-g,0),float3(g,0,1),float3(-g,0,1)};
        float3 q=p; q.xz=rot(q.xz,.5); q.xy=rot(q.xy,.3);
        r=un(r,length(p)-.20,3);
        for(int i=0;i<6;i++){ float3 n=normalize(v[i]); float h=dot(q,n); float3 e=n*clamp(h,-.58,.58);
            r=un(r,length(q-e)-.018,4); float3 c=n*(h<0?-.58:.58); r=un(r,length(q-c)-.075,8); }
        // edges between neighbours
        for(int i=0;i<6;i++)for(int j=i+1;j<6;j++)for(int s=0;s<2;s++){ float3 a=normalize(v[i])*.58,b=normalize(v[j])*.58; if(s)b=-b; if(dot(a,b)<0)continue;
            for(int t=0;t<2;t++){ float3 A=t?-a:a,B=t?-b:b; float3 ba=B-A,pa=q-A; float h=clamp(dot(pa,ba)/dot(ba,ba),0.0,1.0); r=un(r,length(pa-ba*h)-.012,4);} }
        float3 o=p; o.xy=rot(o.xy,-.22); o.yz=rot(o.yz,-.06);
        r=un(r,strands(o,1.50,.16,.19,4,.0095,6),4);
        r=un(r,torusY(o,1.50,.012),7);
        for(int i=0;i<5;i++){ float a=float(i)*2*PI/5+.62; float3 c=float3(cos(a)*1.50,0,sin(a)*1.50); float3 s=o-c; float d=length(s)-.19;
            r=un(r,max(d,-(abs(s.y)-.05)),2); r=un(r,max(length(s)-.183,abs(s.y)-.05),((u.tone==1||u.tone==2)&&i==0)?9:3); }
    } else {
        float rr=length(p.xy);
        float hs=length(float2(rr-1.16,max(abs(p.z)-.20,0.0)))-.075; r=un(r,hs,2);
        r=un(r,length(float2(rr-1.075,abs(p.z)-.215))-.018,7);
        // blades
        if(rr<1.2){ float n=9.0; float a=atan2(p.y,p.x)+1.05*rr*rr*.75+.0; float sec=2*PI/n; float aa=a-sec*round(a/sec);
            float wd=mix(.30,.27,saturate(rr))*sec*rr*1.30; float t=aa*rr; float z=p.z-t*.62-.02;
            float2 q=float2(abs(t)-wd,abs(z)-.012); float bl=length(max(q,0.0))+min(max(q.x,q.y),0.0)-.018;
            bl=max(bl,max(rr-1.03,.22-rr)); r=un(r,bl*.55,6);
            for(int s=-1;s<=1;s+=2){ float a2=aa+sec*float(s); float t2=a2*rr; float z2=p.z-t2*.62-.02; float2 q2=float2(abs(t2)-wd,abs(z2)-.012); float b2=length(max(q2,0.0))+min(max(q2.x,q2.y),0.0)-.018; b2=max(b2,max(rr-1.03,.22-rr)); r=un(r,b2*.55,6);} }
        r=un(r,smin(cylZ(p-float3(0,0,.05),.33,.20,.08),length(p-float3(0,0,-.05))-.34,.05),2);
        r=un(r,length(float2(rr-.235,p.z-.262))-.017,7);
        r=un(r,cylZ(p-float3(0,0,.265),.115,.03,.02),3);
        // the heat behind the blades
        r=un(r,length(float2(rr-.52,p.z+.36))-.055,3); r=un(r,length(float2(rr-.84,p.z+.36))-.055,3);
        float3 q=p; q.yz=rot(q.yz,-.12); q.xy=rot(q.xy,-.20);
        r=un(r,strands(q-float3(0,-.30,0),1.60,.18,.22,4,.0105,6),4);
    }
    return r; }
static float3 lin(float3 c){ return pow(c,2.2); }
static float3 hue(float x,constant U&u){ // left to right: aqua, ice, lilac
    float3 a,b,c;
    if(u.light==0){ a=lin(float3(.10,.95,.80)); b=lin(float3(.25,.62,1.0)); c=lin(float3(.62,.40,1.0)); }
    else { a=lin(float3(.0,.70,.64)); b=lin(float3(.10,.50,.95)); c=lin(float3(.50,.28,.92)); }
    if(u.tone==3){ float3 g=u.light?lin(float3(.55,.64,.71)):lin(float3(.20,.28,.36)); a=b=c=g; }
    float t=saturate(x*.5+.5); return t<.5?mix(a,b,t*2):mix(b,c,t*2-1); }
static float3 warm(float x,constant U&u){ float t=saturate(x*.5+.5);
    if(u.tone==2) return mix(lin(float3(1,.42,.12)),lin(float3(1,.16,.26)),t);
    return u.light?mix(lin(float3(1,.60,.16)),lin(float3(.95,.38,.10)),t):mix(lin(float3(1,.70,.30)),lin(float3(1,.42,.14)),t); }
static float3 emit(int m,float3 p,constant U&u){
    float sx=u.scene==0?p.x/1.15:p.x/1.5; bool w=(u.tone==1||u.tone==2);
    float k=u.light?1.15:1.0;
    if(m==3){ float3 c=(w&&u.scene!=1)?warm(sx,u):hue(sx,u); if(u.scene==2&&length(p.xy)>.3&&u.tone==0) return c*1.9*k; return c*(u.scene==1?1.9:1.0)*k; }
    if(m==4) return hue(p.x/1.7,u)*(u.light?1.2:1.9);
    if(m==7) return ((w&&u.scene!=1)?warm(sx,u):hue(sx,u))*2.6*k;
    if(m==8) return hue(p.x/.6,u)*3.2*k;
    if(m==9) return warm(u.light?.6:-.1,u)*(u.light?1.5:2.5);
    return 0; }
static float box(float3 d,float3 c,float3 up,float2 s,float soft){ c=normalize(c); float3 x=normalize(cross(up,c)),y=cross(c,x); float z=dot(d,c); if(z<=.01) return 0; float2 q=abs(float2(dot(d,x),dot(d,y))/z)-s; return 1-smoothstep(0.0,soft,max(q.x,q.y)); }
static float3 env(float3 d,constant U&u){
    float3 up=float3(0,1,0.001);
    if(u.light==0){
        float3 e=mix(float3(.010,.020,.036),float3(.035,.075,.115),smoothstep(-.6,.9,d.y));
        e+=float3(1.0,1.08,1.15)*3.4*box(d,float3(-.35,1.0,.75),up,float2(.62,.26),.10);
        e+=lin(float3(.35,1.,.90))*3.0*box(d,float3(-1.0,.10,.25),up,float2(.20,1.0),.12);
        e+=lin(float3(.70,.55,1.0))*3.4*box(d,float3(1.0,.18,.10),up,float2(.22,1.0),.12);
        e+=lin(float3(.45,.72,1.0))*1.8*box(d,float3(.25,-.9,.4),up,float2(.8,.18),.2);
        e+=float3(.9,1,1.1)*2.2*box(d,float3(.5,.6,-1.0),up,float2(.9,.12),.1);
        return e; }
    float3 e=mix(float3(.40,.52,.62),float3(.93,.98,1.02),smoothstep(-.7,.6,d.y));
    e*=1-.55*exp(-pow((d.y+.04)/.16,2.0));
    e+=float3(1,1,1)*2.0*box(d,float3(-.35,1.0,.75),up,float2(.70,.30),.10);
    e=mix(e,lin(float3(.30,.86,.82))*1.25,.75*box(d,float3(-1.0,.05,.25),up,float2(.24,1.0),.15));
    e=mix(e,lin(float3(.62,.52,.95))*1.25,.75*box(d,float3(1.0,.10,.10),up,float2(.26,1.0),.15));
    return e; }
static float mapAll(float3 p,constant U&u,thread int&m){ M s=solid(p,u); float g=abs(glass(p,u)); if(g<s.d){m=0;return g;} m=s.m; return s.d; }
static float3 nrm(float3 p,constant U&u,int m){ float2 e=float2(1,-1)*.0007; 
    #define F(q) (m==0?glass(q,u):solid(q,u).d)
    return normalize(e.xyy*F(p+e.xyy)+e.yyx*F(p+e.yyx)+e.yxy*F(p+e.yxy)+e.xxx*F(p+e.xxx)); }
static float3 cosdir(float3 n,thread uint4&s){ float a=2*PI*rnd(s),z=2*rnd(s)-1,r=sqrt(1-z*z); return normalize(n+float3(r*cos(a),r*sin(a),z)*.999); }
static float3 rough(float3 r,float k,thread uint4&s){ float a=2*PI*rnd(s),z=2*rnd(s)-1,q=sqrt(1-z*z); return normalize(r+float3(q*cos(a),q*sin(a),z)*k*sqrt(rnd(s))); }
kernel void render(constant U&u [[buffer(0)]], device float4*acc [[buffer(1)]], device float4*glow [[buffer(2)]], uint2 id [[thread_position_in_grid]]){
    uint i=id.y*u.w+id.x; float4 sum=0; float3 gl=0;
    for(uint k=0;k<u.spp;k++){
        uint4 s=uint4(id.x,id.y,u.seed*977u+k,u.seed+k*31u); nxt(s);nxt(s);
        float2 px=(float2(id)+float2(rnd(s),rnd(s))-.5*float2(u.w,u.h))/float(u.h)*2; px.y=-px.y; px-=u.off;
        float f=tan(u.fov*.5*PI/180);
        float3 ro=float3(0,0,u.dist),rd=normalize(float3(px*f,-1));
        ro.yz=rot(ro.yz,-u.pitch); rd.yz=rot(rd.yz,-u.pitch); ro.xz=rot(ro.xz,-u.yaw); rd.xz=rot(rd.xz,-u.yaw);
        float3 rd0=rd,thr=1,col=0; float al=1; bool through=true; int depth=0;
        for(;depth<12;depth++){
            float t=0; int m=-1; bool hit=false; float far=u.dist+4;
            // skip to the bounding sphere
            float b=dot(ro,rd),c=dot(ro,ro)-2.75*2.75,h=b*b-c; if(h<0){} else { t=max(0.0,-b-sqrt(h)); far=-b+sqrt(h);
                for(int n=0;n<700&&t<far;n++){ float d=mapAll(ro+rd*t,u,m); if(d<.0004+.00006*t){hit=true;break;} t+=d*.92; } }
            if(!hit){ if(through&&dot(rd,rd0)>.90){ al=0; } else col+=thr*env(rd,u); break; }
            float3 p=ro+rd*t; 
            if(m==3||m==4||m==7||m==8||m==9){ float3 e=emit(m,p,u); float3 n=nrm(p,u,m); float ndv=saturate(-dot(n,rd)); if(m==3&&u.scene==1&&length(p)<.3) e*=mix(.75,2.1,ndv*ndv);
                if(m==3&&u.scene==0) e*=mix(.55,1.35,pow(ndv,1.5)); if(m==3) e*=mix(.7,1.25,ndv);
                col+=thr*e; if(depth<6) gl+=thr*e*(m==4?.8:1.0)/float(u.spp);
                float fr=.04+.96*pow(1-ndv,5.0); if((m==3)&&rnd(s)<fr+.08){ thr*=.9; rd=reflect(rd,n); ro=p+n*.003; through=false; continue; } break; }
            float3 n=nrm(p,u,m); 
            if(m==0){ bool in=dot(rd,n)>0; float3 nn=in?-n:n; float eta=in?1.46:1/1.46; float cs=-dot(rd,nn); float r0=.035; float fr=r0+(1-r0)*pow(1-cs,5.0); float3 rf=refract(rd,nn,eta);
                if(all(rf==0)||rnd(s)<fr){ rd=reflect(rd,nn); ro=p+nn*.0016; if(!in) through=false; }
                else { rd=rf; ro=p-nn*.0016; if(in) thr*=u.light?float3(.93,.975,.985):float3(.92,.985,1.0); } continue; }
            if(dot(n,rd)>0) n=-n; through=false; float cs=saturate(-dot(n,rd)); float fr=pow(1-cs,5.0);
            if(m==1||m==2){ float3 F0=u.light?(m==2?float3(.86,.91,.95):float3(.40,.50,.58)):(m==2?float3(.42,.52,.64):float3(.12,.16,.21)); thr*=F0+(1-F0)*fr; rd=rough(reflect(rd,n),m==2?.16:.3,s); if(dot(rd,n)<=0) break; ro=p+n*.002; }
            else if(m==6){ float3 base=u.light?float3(.70,.79,.86):float3(.045,.080,.125); if(rnd(s)<.10+.90*fr){ rd=rough(reflect(rd,n),.10,s);} else { thr*=base; rd=cosdir(n,s);} ro=p+n*.002; if(dot(rd,n)<=0) break; }
            else { float3 base=u.light?float3(.52,.62,.70):float3(.030,.048,.072); if(rnd(s)<.06+.94*fr){ rd=rough(reflect(rd,n),.08,s);} else { thr*=base; rd=cosdir(n,s);} ro=p+n*.002; if(dot(rd,n)<=0) break; }
            if(depth>4){ float q=max(max(thr.x,thr.y),thr.z); if(rnd(s)>q) break; thr/=max(q,.05); }
        }
        if(any(isnan(col))) col=0; sum+=float4(min(col,14.0),al);
    }
    acc[i]+=sum/float(u.spp); glow[i]+=float4(gl,1);
}
