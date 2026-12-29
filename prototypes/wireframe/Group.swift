import Foundation
import simd
// Sim(3): moves, turns and changes of scale. Exponential and logarithm in closed form (LAWS-2, section 1).
typealias M3 = simd_double3x3
let I3 = matrix_identity_double3x3
func hat(_ w: V3) -> M3 { M3(rows: [V3(0,-w.z,w.y), V3(w.z,0,-w.x), V3(-w.y,w.x,0)]) }
/// x -> s R x + t
struct Sim { var s = 1.0, R = I3, t = V3.zero
  static func * (a: Sim, b: Sim) -> Sim { Sim(s: a.s*b.s, R: a.R*b.R, t: a.s*(a.R*b.t)+a.t) }
  var inv: Sim { Sim(s: 1/s, R: R.transpose, t: -(R.transpose*t)/s) }
  func callAsFunction(_ x: V3) -> V3 { s*(R*x)+t } }
struct X7 { var w: V3, l: Double, u: V3; static func * (k: Double, x: X7) -> X7 { X7(w: k*x.w, l: k*x.l, u: k*x.u) } }
/// phi(z) = (e^z - 1)/z for z = x + iy; a series near 0, so that 0 is no special case.
func phi(_ x: Double, _ y: Double) -> SIMD2<Double> {
  if x*x+y*y < 0.25 { var p = SIMD2(1.0,0.0), k = SIMD2(1.0,0.0); for n in 2...18 { k = SIMD2(k.x*x-k.y*y, k.x*y+k.y*x)/Double(n); p += k }; return p }
  let e = Foundation.exp(x), a = e*cos(y)-1, b = e*sin(y), d = x*x+y*y; return SIMD2((a*x+b*y)/d, (b*x-a*y)/d) }
func expSim(_ X: X7) -> Sim { let a = simd_length(X.w), K = a > 0 ? hat(X.w/a) : M3(0), e = phi(X.l,0).x, p = phi(X.l,a), K2 = K*K; return Sim(s: Foundation.exp(X.l), R: I3+sin(a)*K+(2*sin(a/2)*sin(a/2))*K2, t: (e*I3+p.y*K+(e-p.x)*K2)*X.u) }
func logSim(_ g: Sim) -> X7 { var q = simd_quatd(g.R); if q.real < 0 { q = simd_quatd(vector: -q.vector) }   // the short way round
  let th = 2*atan2(simd_length(q.imag), q.real), n = simd_length(q.imag) > 1e-300 ? simd_normalize(q.imag) : V3(0,0,1), l = Foundation.log(g.s), e = phi(l,0).x, p = phi(l,th), d = p.x*p.x+p.y*p.y, par = simd_dot(n,g.t)*n, per = g.t-par; return X7(w: th*n, l: l, u: par/e+(p.x*per-p.y*simd_cross(n,per))/d) }
/// Contact number of two balls: 1 touching, more: apart, less: cutting. The Lorentz product of two vectors of SO(4,1).
func contact(_ a: V3, _ ra: Double, _ b: V3, _ rb: Double) -> Double { (simd_length_squared(a-b)-ra*ra-rb*rb)/(2*ra*rb) }
