import Metal
import Foundation
struct U { var scene:Int32,light:Int32,tone:Int32; var level:Float; var w:UInt32,h:UInt32,seed:UInt32,spp:UInt32; var yaw:Float,pitch:Float,dist:Float,fov:Float; var off:SIMD2<Float> }
func blur(_ a:[Float],_ w:Int,_ h:Int,_ s:Float)->[Float]{ let k=Int(s*3); var g=(-k...k).map{exp(-Float($0*$0)/(2*s*s))}; let t=g.reduce(0,+); g=g.map{$0/t}
  func pass(_ a:[Float],_ w:Int,_ h:Int)->[Float]{ var o=[Float](repeating:0,count:w*h*3); o.withUnsafeMutableBufferPointer{ o in let O=UncheckedBox(o); a.withUnsafeBufferPointer{ a in let A=UncheckedBox(a); g.withUnsafeBufferPointer{ g in let G=UncheckedBox(g)
    DispatchQueue.concurrentPerform(iterations:h){ y in for x in 0..<w { var r:Float=0,gg:Float=0,b:Float=0; let lo=max(0,x-k),hi=min(w-1,x+k); if lo<=hi { for i in lo...hi { let q=G.v[i-x+k],p=(y*w+i)*3; r+=A.v[p]*q; gg+=A.v[p+1]*q; b+=A.v[p+2]*q } }; let p=(x*h+y)*3; O.v[p]=r; O.v[p+1]=gg; O.v[p+2]=b } } } } }; return o }
  return pass(pass(a,w,h),h,w) }
func tm(_ v:[Float])->[Float]{ let m=max(v[0],max(v[1],v[2])); if m<1e-6 {return [0,0,0]}; let t=1-exp(-m*1.25); let w=max(0,min(1,(m-2.0)/6)); return v.map{ let s=$0/m*t; return s+(t-s)*w } }
struct UncheckedBox<T>:@unchecked Sendable{ let v:T; init(_ v:T){self.v=v} }
func post(_ A:UnsafeMutablePointer<Float>,_ G:UnsafeMutablePointer<Float>,_ w:Int,_ h:Int,_ n:Float,_ light:Bool)->Data{
  var g=[Float](repeating:0,count:w*h*3); for i in 0..<w*h { for c in 0..<3 { g[i*3+c]=G[i*4+c]/n } }
  let u=Float(h)/600; let b1=blur(g,w,h,5*u),b2=blur(g,w,h,16*u),b3=blur(g,w,h,44*u); var o=Data(count:w*h*4)
  o.withUnsafeMutableBytes{ (o:UnsafeMutableRawBufferPointer) in for y in 0..<h { for x in 0..<w { let i=y*w+x; let al=min(1,A[i*4+3]/n)
    var e=Float(min(min(x,w-1-x),min(y,h-1-y)))/(70*u); e=min(1,max(0,e)); e=e*e*(3-2*e)
    var b=[Float](repeating:0,count:3); for c in 0..<3 { b[c]=(b1[i*3+c]*0.40+b2[i*3+c]*0.32+b3[i*3+c]*0.30)*e*(light ? 0.6:1) }
    let bm=max(b[0],max(b[1],b[2])); var pm=[Float](repeating:0,count:3); var al2:Float
    if light { let ba=min(0.8,1-exp(-bm*1.5))*(1-al); al2=min(1,al+ba); let v=tm((0..<3).map{A[i*4+$0]/n+b[$0]*al*0.4}); for c in 0..<3 { pm[c]=v[c]+b[c]/max(bm,1e-6)*ba*0.95 } }
    else { let ba=(1-exp(-bm*1.25))*(1-al); al2=min(1,al+ba); let v0=(0..<3).map{A[i*4+$0]/n+b[$0]}; let v=tm(v0); for c in 0..<3 { pm[c]=v[c] } }
    let mx=max(pm[0],max(pm[1],pm[2])); if mx>al2 { al2=min(1,mx) }
    for c in 0..<3 { let v=al2>1e-4 ? min(1,max(0,pm[c]/al2)):0; o[i*4+c]=UInt8(pow(v,1/2.2)*255+0.5) }; o[i*4+3]=UInt8(al2*255+0.5) } } }
  return o }
let a=CommandLine.arguments; let dev=MTLCreateSystemDefaultDevice()!; let q=dev.makeCommandQueue()!
let lib=try! dev.makeLibrary(source: String(contentsOfFile:"rt.metal",encoding:.utf8),options:nil); let ps=try! dev.makeComputePipelineState(function: lib.makeFunction(name:"render")!)
// name scene light tone level w h passes yaw pitch dist fov ox oy
for job in a.dropFirst() { let j=job.split(separator:","); func f(_ i:Int)->Float{Float(j[i])!}
  let w=Int(j[5])!,h=Int(j[6])!,n=Int(j[7])!; let t0=Date()
  let A=dev.makeBuffer(length:w*h*16,options:.storageModeShared)!,G=dev.makeBuffer(length:w*h*16,options:.storageModeShared)!; memset(A.contents(),0,w*h*16); memset(G.contents(),0,w*h*16)
  for p in 0..<n { autoreleasepool { var u=U(scene:Int32(j[1])!,light:Int32(j[2])!,tone:Int32(j[3])!,level:f(4),w:UInt32(w),h:UInt32(h),seed:UInt32(p+1),spp:4,yaw:f(8),pitch:f(9),dist:f(10),fov:f(11),off:SIMD2(f(12),f(13)))
    let cb=q.makeCommandBuffer()!,e=cb.makeComputeCommandEncoder()!; e.setComputePipelineState(ps); e.setBytes(&u,length:MemoryLayout<U>.stride,index:0); e.setBuffer(A,offset:0,index:1); e.setBuffer(G,offset:0,index:2)
    e.dispatchThreads(MTLSize(width:w,height:h,depth:1),threadsPerThreadgroup:MTLSize(width:16,height:16,depth:1)); e.endEncoding(); cb.commit(); cb.waitUntilCompleted(); if let er=cb.error {print(er)} } }
  let out=post(A.contents().bindMemory(to:Float.self,capacity:w*h*4),G.contents().bindMemory(to:Float.self,capacity:w*h*4),w,h,Float(n),j[2]=="1"); try! out.write(to:URL(fileURLWithPath:"raw/\(j[0]).rgba")); print(j[0],w,h,n,String(format:"%.1fs",Date().timeIntervalSince(t0))) }
