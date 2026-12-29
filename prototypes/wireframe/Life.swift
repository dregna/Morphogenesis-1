import Foundation
import simd
// THE LIFE OF THE ONE BODY (LAWS-2, sections 2 and 3). Double precision. Every move of substance is a rotation of one pair of amplitudes, so amount cannot be made or lost.
struct C { var r: Double, i: Double
  @inline(__always) init(_ r: Double, _ i: Double = 0) { self.r = r; self.i = i }
  @inline(__always) var n: Double { r*r + i*i }
  @inline(__always) var conj: C { C(r, -i) }
  @inline(__always) static func + (x: C, y: C) -> C { C(x.r+y.r, x.i+y.i) }
  @inline(__always) static func - (x: C, y: C) -> C { C(x.r-y.r, x.i-y.i) }
  @inline(__always) static func * (x: C, y: C) -> C { C(x.r*y.r-x.i*y.i, x.r*y.i+x.i*y.r) }
  @inline(__always) static func * (s: Double, y: C) -> C { C(s*y.r, s*y.i) } }
@inline(__always) func cis(_ t: Double) -> C { C(cos(t), sin(t)) }
/// Conservative gate exp(-i th [[0,U],[U*,0]]), from an action. U carries j's value to i. Returns the amount that went j -> i: the Noether current of this step.
@inline(__always) func hop(_ x: inout C, _ y: inout C, _ U: C, _ c: Double, _ s: Double) -> Double {
  let p = x.n, uy = U*y, ux = U.conj*x
  let nx = C(c*x.r + s*uy.i, c*x.i - s*uy.r), ny = C(c*y.r + s*ux.i, c*y.i - s*ux.r); x = nx; y = ny; return x.n - p }
/// Directed gate: the pair's amounts go towards shares wx : wy (e = exp(-rate dt)). A rotation in the plane (|x|,|y|). Returns the amount that went y -> x.
@inline(__always) func lead(_ x: inout C, _ y: inout C, _ U: C, _ wx: Double, _ wy: Double, _ e: Double) -> Double {
  let p = x.n, q = y.n, M = p + q; if M < 1e-300 { return 0 }
  let g = M*wx/(wx+wy), p2 = min(max(g + (p-g)*e, 0), M), q2 = M - p2
  let nx = p > 1e-280 ? (p2/p).squareRoot()*x : (p2/q).squareRoot()*(U*y)
  let ny = q > 1e-280 ? (q2/q).squareRoot()*y : (q2/p).squareRoot()*(U.conj*x)
  x = nx; y = ny; return p2 - p }
typealias V3 = SIMD3<Double>
/// The connection: phase of <n_i|n_j> of the spin-1/2 states along the two normals, to the power Q. Round a loop: Q/2 times the solid angle of the normals, the curvature enclosed.
func carrier(_ a: V3, _ b: V3, _ Q: Int) -> C {
  func sp(_ n: V3) -> (Double, C) { let c = max(0,(1+n.z)/2).squareRoot(), s2 = max(0,(1-n.z)/2).squareRoot(), h = (n.x*n.x+n.y*n.y).squareRoot(); return (c, h > 1e-14 ? C(s2*n.x/h, s2*n.y/h) : C(s2)) }
  let p = sp(a), q = sp(b), w = C(p.0*q.0) + p.1.conj*q.1, m = w.n.squareRoot(); let u = m > 1e-12 ? (1/m)*w : C(1)
  var r = C(1); let v = Q < 0 ? u.conj : u; for _ in 0..<abs(Q) { r = r*v }; return (1/r.n.squareRoot())*r }

struct Law { var N = 1_100_000.0, dt = 0.1, w = 0.1, g = 3.0, kT = 0.15, kC = 0.15, kW = 1.0, kD = 4.0, tau = 6.0, L = 14.0, beta = 3.0, vmin = 0.2, V = 1.0, vessel = 0.12
  var qb = 1.0, qd = 0.02, rest = 0.6, share = 0.382, Q = 1.0
  var m = 6.0, K = 54.0, h = 0.14, lam = 0.75, open = 1.6, close = 1.2, shade = 4.0, p = 2.0, jitter = 0.01, need = 1.0, gamma = 1.0, most = 1.6      // m: younger sisters before the first child; K: younger sisters before the shade; h: e-folds per organ
  var breakPhase = 0.0, damp = 0.0, noReturn = 0.0, conjMix = 0.0, noAge = 0.0, noShade = 0.0, shuffle = 0.0, seed = 1.0
  static let names: [(String, WritableKeyPath<Law, Double>)] = [("N",\.N),("dt",\.dt),("w",\.w),("g",\.g),("kT",\.kT),("kC",\.kC),("kW",\.kW),("kD",\.kD),("tau",\.tau),("L",\.L),("beta",\.beta),("vmin",\.vmin),("V",\.V),("vessel",\.vessel),("qb",\.qb),("qd",\.qd),("rest",\.rest),("share",\.share),("Q",\.Q),("m",\.m),("K",\.K),("h",\.h),("lam",\.lam),("open",\.open),("close",\.close),("shade",\.shade),("p",\.p),("jitter",\.jitter),("need",\.need),("gamma",\.gamma),("most",\.most),("break",\.breakPhase),("damp",\.damp),("noreturn",\.noReturn),("conj",\.conjMix),("noage",\.noAge),("noshade",\.noShade),("shuffle",\.shuffle),("seed",\.seed)] }

struct Rng { var s: UInt64; init(_ x: UInt64) { s = x &* 0x9E3779B97F4A7C15 | 1; for _ in 0..<8 { _ = u() } }
  mutating func u() -> Double { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s >> 11) / 9007199254740992 } }

/// THE PLACE OF A NEW ORGAN: the angle on the edge of the bare tip where the summed inhibition of the older sisters is least. d ln r / ds = lam: the crown is a cone (or, unrolled, a cylinder).
/// Contact number of two balls c = (d^2 - r1^2 - r2^2)/(2 r1 r2); inhibition (2/(1+c))^p.
struct Tip { let n = 72; var cosT: [Double], sinT: [Double], R: [Double], Z: [Double]                     // R[k]: distance from the axis of the sister born k births ago, when the newborn stands at 1
  let w2: Double, z1: Double, p: Double; init(_ L: Law) { let n = 72; cosT = (0..<n).map { cos(2 * .pi*Double($0)/Double(n)) }; sinT = (0..<n).map { sin(2 * .pi*Double($0)/Double(n)) }; w2 = 2*L.h; z1 = -(1-L.lam*L.lam).squareRoot()/L.lam; p = L.p; R = (0...64).map { exp(L.lam*L.h*Double($0)) }; let z = z1; Z = R.map { z*$0 } }
  /// x, y: cos and sin of the angles of the older sisters, x[0] the youngest (one birth ago)
  func place(_ x: [Double], _ y: [Double], _ count: Int) -> Double {
    func sum(_ c: Double, _ s: Double) -> Double { var v = 0.0; for k in 0..<count { let r = R[k+1], dz = Z[k+1]-z1, a = c - r*x[k], b = s - r*y[k], d2 = a*a+b*b+dz*dz, cc = (d2 - w2*(1+r*r))/(2*w2*r), q = 2/max(1+cc, 0.02); v += q*q }; return v }
    var best = 0, low = Double.infinity; for i in 0..<n { let v = sum(cosT[i], sinT[i]); if v < low { low = v; best = i } }
    let st = 2 * Double.pi/Double(n); var a = Double(best)-1, b = Double(best)+1; for _ in 0..<12 { let c = a+(b-a)*0.381966, d = a+(b-a)*0.618034; if sum(cos(c*st), sin(c*st)) < sum(cos(d*st), sin(d*st)) { b = d } else { a = c } }; return (a+b)/2*st } }

enum Doing: UInt8 { case lives = 0, closes = 1, heir = 2 }
/// Control: a new crown begins on bare ground, without the marks of a settled tip.
nonisolated(unsafe) var BARE = false
let ADJ = 144, SILENT = 30, SETTLED = 40
/// The organism. Organs in slots 0..<top; links between them; sisters in a doubly linked list, eldest first.
// `own`: the arbitrary choice of phase at each organ. Nothing may depend on it (measured).
final class Organism {
  var L: Law; let cap: Int; let tip: Tip; var rng: Rng
  let a, d, own: UnsafeMutablePointer<C>; let clock, C_, last, bt, x, w, e, R, q, q0, f: UnsafeMutablePointer<Double>; let n, ax: UnsafeMutablePointer<V3>
  let mum, eld, yng, up, dn, kids, deg, born, lib: UnsafeMutablePointer<Int32>; let id: UnsafeMutablePointer<Int64>; let on, shaded, doing, mark: UnsafeMutablePointer<UInt8>; let nth, made: UnsafeMutablePointer<Int32>
  let adj, con: UnsafeMutablePointer<Int32>
  let li, lj, lc, lp: UnsafeMutablePointer<Int32>; let lu: UnsafeMutablePointer<C>; let lt: UnsafeMutablePointer<UInt8>; let lf, ld, lsum, lturn: UnsafeMutablePointer<Double>     // flows i <- j of the last step; lsum: all that ever crossed; lturn: the same as a share of what the pair holds (one pulse for each third)
  var free: [Int32] = [], lfree: [Int32] = [], top = 0, ltop = 0, col: [[Int32]] = [], P = 0, E = 0, next: Int64 = 0, t = 0.0, births = 0, deaths = 0, heirs = 0, root = 0, woke = 0.0, died = 0.0
  var order: [Int32] = [], settled: [[Double]] = []
  var onTurn: ((Double) -> Void)?                     // mark (only used by the descent): 1 on the way of the eye, never shaded; 2 a crown beyond the horizon, whose other children wither
  init(_ L: Law, empty: Bool = false) { self.L = L; let cap = max(4000, Int(L.N*2.2)); self.cap = cap; tip = Tip(L); rng = Rng(UInt64(L.seed))
    func m<T>(_ k: Int, _ v: T) -> UnsafeMutablePointer<T> { let p = UnsafeMutablePointer<T>.allocate(capacity: k); p.initialize(repeating: v, count: k); return p }
    a = m(cap,C(0)); d = m(cap,C(0)); own = m(cap,C(1)); clock = m(cap,0); C_ = m(cap,0); last = m(cap,0); bt = m(cap,0); x = m(cap,0); w = m(cap,0); e = m(cap,0); R = m(cap,0); q = m(cap,0); q0 = m(cap,0); f = m(cap,0); n = m(cap,V3(0,0,1)); ax = m(cap,V3(1,0,0))
    mum = m(cap,-1); eld = m(cap,-1); yng = m(cap,-1); up = m(cap,-1); dn = m(cap,-1); kids = m(cap,0); deg = m(cap,0); born = m(cap,0); lib = m(cap,0); id = m(cap,-1); on = m(cap,0); shaded = m(cap,0); doing = m(cap,0); mark = m(cap,0); nth = m(cap,0); made = m(cap,0)
    adj = m(cap*ADJ,-1); con = m(cap*4,-1); let z = cap*5; li = m(z,0); lj = m(z,0); lc = m(z,0); lp = m(z,0); lu = m(z,C(1)); lt = m(z,0); lf = m(z,0); ld = m(z,0); lsum = m(z,0); lturn = m(z,0)
    // Forty settled tips: the marks that lie below the crest of a new crown. Slow start (first interval 1 e-fold), so that the tip finds its angle by itself.
    settled = (0..<SETTLED).map { settle(L, UInt64($0)+7, 200).suffix(SILENT) }.map(Array.init)
    if empty { return }; let r = organ(); a[r] = C(L.N.squareRoot()); x[r] = 1; w[r] = 1; e[r] = 1; root = r; survey() }
  deinit { for p in [a,d,own,lu] { p.deallocate() }; for p in [clock,C_,last,bt,x,w,e,R,q,q0,f,lf,ld,lsum,lturn] { p.deallocate() }; n.deallocate(); ax.deallocate(); for p in [mum,eld,yng,up,dn,kids,deg,born,lib,adj,con,li,lj,lc,lp] { p.deallocate() }; id.deallocate(); for p in [on,shaded,doing,mark,lt] { p.deallocate() }; nth.deallocate(); made.deallocate() }

  func organ() -> Int { let s: Int; if let f = free.popLast() { s = Int(f) } else { s = top; top += 1; precondition(top <= cap, "full") }
    a[s] = C(0); d[s] = C(0); own[s] = C(1); clock[s] = 0; last[s] = t; bt[s] = t; x[s] = 0; w[s] = 0; e[s] = 0; R[s] = 0; q[s] = 1; q0[s] = 0; f[s] = 0; mum[s] = -1; eld[s] = -1; yng[s] = -1; up[s] = -1; dn[s] = -1; kids[s] = 0; deg[s] = 0; born[s] = 0; lib[s] = -1; id[s] = next; next += 1; on[s] = 1; shaded[s] = 0; doing[s] = 0; mark[s] = 0; nth[s] = 0; made[s] = 0; for k in 0..<4 { con[s*4+k] = -1 }; P += 1; return s }
  @discardableResult func link(_ i: Int, _ j: Int, tree: Bool) -> Int { if Int(deg[i]) >= ADJ || Int(deg[j]) >= ADJ { return -1 }
    let l: Int; if let f = lfree.popLast() { l = Int(f) } else { l = ltop; ltop += 1 }
    var u0: UInt64 = 0, u1: UInt64 = 0, u2: UInt64 = 0; func see(_ s: Int) { for k in 0..<Int(deg[s]) { let c = Int(lc[Int(adj[s*ADJ+k])]); if c < 64 { u0 |= 1 << UInt64(c) } else if c < 128 { u1 |= 1 << UInt64(c-64) } else { u2 |= 1 << UInt64(c-128) } } }; see(i); see(j)
    let c = u0 != .max ? (~u0).trailingZeroBitCount : u1 != .max ? 64+(~u1).trailingZeroBitCount : 128+(~u2).trailingZeroBitCount; while col.count <= c { col.append([]) }
    li[l] = Int32(i); lj[l] = Int32(j); lc[l] = Int32(c); lp[l] = Int32(col[c].count); col[c].append(Int32(l)); lt[l] = tree ? 1 : 0; lf[l] = 0; ld[l] = 0; lsum[l] = 0; lturn[l] = 0; lu[l] = own[i]*carrier(n[i], n[j], Int(L.Q))*own[j].conj
    adj[i*ADJ+Int(deg[i])] = Int32(l); deg[i] += 1; adj[j*ADJ+Int(deg[j])] = Int32(l); deg[j] += 1; E += 1; return l }
  func cut(_ l: Int) { for s in [Int(li[l]), Int(lj[l])] { for k in 0..<Int(deg[s]) where adj[s*ADJ+k] == Int32(l) { deg[s] -= 1; adj[s*ADJ+k] = adj[s*ADJ+Int(deg[s])]; break }; for k in 0..<4 where con[s*4+k] == Int32(l) { con[s*4+k] = -1 } }
    let c = Int(lc[l]), p = Int(lp[l]), z = col[c].removeLast(); if Int(z) != l { col[c][p] = z; lp[Int(z)] = Int32(p) }; lfree.append(Int32(l)); E -= 1 }
  @inline(__always) func young(_ c: Double) -> Double { let x = c/L.tau; return exp(-x*x) }

  func birth(_ p: Int) { last[p] = t; births += 1; let s = organ(); mum[s] = Int32(p); nth[s] = made[p]; made[p] += 1
    if lib[p] < 0 { lib[p] = Int32(rng.u()*Double(SETTLED)*2) ; born[p] = Int32(rng.u()*65536) }                  // a new crown: which settled tip, its hand, its turn
    // the older sisters, youngest first; where there are too few, the silent marks below the crest
    var X = [Double](repeating: 0, count: SILENT), Y = X, F = X; var k = 0, o = yng[p]; while o >= 0 && k < SILENT { F[k] = f[Int(o)]; X[k] = cos(F[k]); Y[k] = sin(F[k]); k += 1; o = up[Int(o)] }
    let real = k, S = settled[Int(lib[p])/2], hand = lib[p] & 1 == 0 ? 1.0 : -1.0, turn = Double(born[p])/65536*2 * .pi; var j = 0; while k < SILENT && !BARE { F[k] = turn + hand*S[SILENT-1-j]; X[k] = cos(F[k]); Y[k] = sin(F[k]); k += 1; j += 1 }
    var ang = tip.place(X, Y, k) + L.jitter*(2*rng.u()-1); if L.shuffle != 0 { ang = rng.u()*2 * .pi }; f[s] = ang
    if real > 0, let h = onTurn { var z = abs((ang-F[0])*180 / .pi).truncatingRemainder(dividingBy: 360); if z > 180 { z = 360-z }; h(z) }
    let chi = acos(L.lam), u = ax[p], v = simd_cross(n[p], u), out = cos(ang)*u + sin(ang)*v; n[s] = simd_normalize(cos(chi)*n[p] + sin(chi)*out); ax[s] = simd_normalize(out - simd_dot(out, n[s])*n[s])
    // contacts: the older sisters whose cells share a side with the newborn's, in the unrolled skin
    var near: [(Int, Double)] = []; o = yng[p]; if real > 0 { let sides = neighbours(F, real, ang); var z = [Int32](); while o >= 0 && z.count < real { z.append(o); o = up[Int(o)] }; near = sides.map { (Int(z[$0.0]), $0.1) } }
    if yng[p] >= 0 { dn[Int(yng[p])] = Int32(s); up[s] = yng[p] } else { eld[p] = Int32(s) }; yng[p] = Int32(s); kids[p] += 1
    con[s*4+3] = Int32(link(s, p, tree: true)); for (k, e) in near.prefix(3).enumerated() { con[s*4+k] = Int32(link(s, e.0, tree: false)) }
    // the first gift: one rotation of the pair (mother, empty child); the child begins in the mother's phase, carried along the link
    let U = own[s]*carrier(n[s], n[p], Int(L.Q))*own[p].conj; a[s] = L.share.squareRoot()*(U*a[p]); a[p] = (1-L.share).squareRoot()*a[p] }
  /// Sides of the newborn's cell in the unrolled skin (s, angle), shared with older sisters: (how many births ago - 1, length).
  func neighbours(_ F: [Double], _ count: Int, _ me: Double) -> [(Int, Double)] { let B = 1.35*(2*L.h).squareRoot(); var P: [SIMD2<Double>] = [SIMD2(-B,-B),SIMD2(B,-B),SIMD2(B,B),SIMD2(-B,B)], W = [-1,-1,-1,-1]
    for k in 0..<count { var df = (F[k]-me).truncatingRemainder(dividingBy: 2 * .pi); if df > .pi { df -= 2 * .pi }; if df < -.pi { df += 2 * .pi }; let v = SIMD2(L.h*Double(k+1), df), lim = simd_length_squared(v)/2; if abs(df) > 2*B || v.x > 2*B { continue }
      if !P.contains(where: { simd_dot($0,v) > lim }) { continue }; var Q: [SIMD2<Double>] = [], U: [Int] = []; for j in 0..<P.count { let p = P[j], q = P[(j+1)%P.count], A = simd_dot(p,v)-lim, D = simd_dot(q,v)-lim; if A <= 0 { Q.append(p); U.append(W[j]); if D > 0 { Q.append(p+(q-p)*(A/(A-D))); U.append(k) } } else if D <= 0 { Q.append(p+(q-p)*(A/(A-D))); U.append(W[j]) } }; P = Q; W = U }
    var out: [(Int, Double)] = []; for j in 0..<P.count where W[j] >= 0 { let e = simd_distance(P[j], P[(j+1)%P.count]); if e > 0.12*B { out.append((W[j], e)) } }; return out.sorted { $0.1 > $1.1 || ($0.1 == $1.1 && $0.0 < $1.0) } }
  @inline(__always) private func pass(_ x: inout C, _ y: inout C, _ f: Double, _ Uyx: C) { let p = x.n, q = y.n; if p < 1e-300 { return }; if q > 1e-280 { y = ((q+f*p)/q).squareRoot()*y } else { y = f.squareRoot()*(Uyx*x) }; x = (1-f).squareRoot()*x }
  /// An end dies: all it still holds goes to its neighbours, shares by hunger, by complete rotations.
  func death(_ s: Int) { var W = 0.0; for k in 0..<Int(deg[s]) { let l = Int(adj[s*ADJ+k]); W += C_[li[l] == Int32(s) ? Int(lj[l]) : Int(li[l])] }
    for k in 0..<Int(deg[s]) { let l = Int(adj[s*ADJ+k]), me = li[l] == Int32(s), o = me ? Int(lj[l]) : Int(li[l]), f = k == Int(deg[s])-1 ? 1 : min(1, C_[o]/max(W, 1e-300)); W -= C_[o]; let U = me ? lu[l].conj : lu[l]; let m = a[s].n+d[s].n; pass(&a[s], &a[o], f, U); pass(&d[s], &d[o], f, U); lsum[l] += me ? -(m-a[s].n-d[s].n) : m-a[s].n-d[s].n }
    remove(s) }
  func remove(_ s: Int) { while deg[s] > 0 { cut(Int(adj[s*ADJ])) }
    let p = Int(mum[s]); if p >= 0 { if up[s] >= 0 { dn[Int(up[s])] = dn[s] } else { eld[p] = dn[s] }; if dn[s] >= 0 { up[Int(dn[s])] = up[s] } else { yng[p] = up[s] }; kids[p] -= 1 } 
    on[s] = 0; id[s] = -1; free.append(Int32(s)); P -= 1; deaths += 1 }
  /// The tip of a crown dies: the link to its youngest child has shrunk to nothing. The child takes the mother's place with all its links (contraction). Seen from the place: the slot stays, the organ in it is now the child.
  func succeed(_ p: Int, _ g: Int) { var U = C(1); for k in 0..<Int(deg[g]) { let l = Int(adj[g*ADJ+k]); if lt[l] != 0 { U = li[l] == Int32(p) ? lu[l] : lu[l].conj } }
    let A = a[p].n + a[g].n, D = d[p].n + d[g].n, y = U*a[g], z = U*d[g]; if a[g].n > 1e-280 { a[p] = (A/y.n).squareRoot()*y }; if d[g].n > 1e-280 { d[p] = (D/z.n).squareRoot()*z }
    a[g] = C(0); d[g] = C(0); clock[p] = clock[g]; bt[p] = bt[g]; let i = id[g]; remove(g); id[p] = i; heirs += 1 }

  /// The root dies when only one child is left: all it holds goes to that child by a complete rotation, and the child is the root.
  func reroot() -> Bool { let r = root; guard kids[r] == 1 else { return false }; let g = Int(eld[r]); var U = C(1); for k in 0..<Int(deg[r]) { let l = Int(adj[r*ADJ+k]); if lt[l] != 0 { U = li[l] == Int32(g) ? lu[l] : lu[l].conj } }; pass(&a[r], &a[g], 1, U); pass(&d[r], &d[g], 1, U); mum[g] = -1; up[g] = -1; dn[g] = -1; kids[r] = 0; eld[r] = -1; yng[r] = -1; root = g; w[g] = 1; e[g] = 1; x[g] = 1; remove(r); survey(); return true }
  func inside(_ h: Double) { let eW = exp(-L.kW*h), s4 = L.shade; for s in 0..<top where on[s] != 0 {
      var x = a[s], y = d[s]; x = cis(-h*L.g*x.n/(x.n+4))*x                 // from the energy g (n - 4 ln(1 + n/4))
      if L.breakPhase != 0 { let r = L.breakPhase*h, ch = cosh(r), sh = sinh(r); x = C(ch*x.r - sh*x.i, ch*x.i - sh*x.r) }   // control: from an action, not phase symmetric
      if L.damp != 0 { let f = exp(-L.damp*h); x = f*x; y = f*y }                                                             // control: phase symmetric, not from an action
      let v = L.vmin + (shaded[s] != 0 || doing[s] == 1 ? 0 : L.V*young(clock[s])); let bx = x, by = y, z = lead(&x, &y, C(1), v, 1, eW); if z > 0 { if L.noReturn != 0 { x = bx; y = by } else { woke += z } } else { died -= z }
      a[s] = x; d[s] = y; clock[s] += h*(1 + L.beta*x.n/(L.qb + x.n) + (shaded[s] != 0 ? s4 : 0)) } }
  func hunger() { for s in 0..<top where on[s] != 0 { C_[s] = doing[s] == 1 ? 1e-6 : shaded[s] != 0 || mark[s] == 2 ? 0.004 : young(clock[s]) + (kids[s] == 0 && clock[s] > L.L ? 1e-6 : L.vessel) } }
  func links(_ h: Double) { let c = cos(L.w*h), s = (1.0.addingProduct(-c, c)).squareRoot(), eT = exp(-L.kT*h), eC = exp(-L.kC*h), eD = exp(-L.kD*h), cm = cos(L.conjMix*h), sm = sin(L.conjMix*h)
    func sweep(_ k: Int, _ first: Bool) { col[k].withUnsafeBufferPointer { q in for z in q { let l = Int(z), i = Int(li[l]), j = Int(lj[l]), U = lu[l]
        if first { lf[l] += hop(&a[i], &a[j], U, c, s) }
        ld[l] += lead(&d[i], &d[j], U, C_[i], C_[j], doing[i] == 1 || doing[j] == 1 || shaded[i] != 0 || shaded[j] != 0 ? eD : lt[l] != 0 ? eT : eC)
        if L.conjMix != 0 { let x = a[i], y = a[j]; a[i] = cm*x - sm*y.conj; a[j] = cm*y + sm*x.conj }
        if !first { lf[l] += hop(&a[i], &a[j], U, c, s) } } } }
    for l in 0..<ltop { lf[l] = 0; ld[l] = 0 }
    for k in 0..<col.count { sweep(k, true) }; for k in (0..<col.count).reversed() { sweep(k, false) }
    for l in 0..<ltop { let z = lf[l]+ld[l]; if z != 0 { lsum[l] += z; let i = Int(li[l]), j = Int(lj[l]); lturn[l] += 3*z/(a[i].n+d[i].n+a[j].n+d[j].n+0.05) } } }
  /// Walks the tree from the root: order (sisters together, eldest first), rank R (younger sisters, by their room), shade, room w, and what lives in each crown (q).
  func survey() { order.removeAll(keepingCapacity: true); order.reserveCapacity(P); order.append(Int32(root)); var k = 0; while k < order.count { let p = Int(order[k]); k += 1; let begin = order.count; var c = eld[p]; while c >= 0 { order.append(c); c = dn[Int(c)] }
      var r = 0.0, i = order.count-1; while i >= begin { let s = Int(order[i]); R[s] = r; r += e[s]; if shaded[s] == 0 && L.noShade == 0 && mark[s] == 0 && (R[s] >= L.K || shaded[p] != 0 || mark[p] == 2) { shaded[s] = 1 }; i -= 1 } }
    for i in 0..<order.count { q[Int(order[i])] = 1 }
    // room: every tip wants the same skin; reckoned from the bare tip outwards, for the skin at a distance sig from the tip is wider by e^(2 lam sig)
    q0[root] = 0; for i in stride(from: order.count-1, through: 1, by: -1) { let s = Int(order[i]), p = Int(mum[s]), y = x[s], g = y*y*(3-2*y); e[s] = g; if s == Int(yng[p]) { q0[p] = 0 }; let u = g*min(L.most, pow(q[s]*L.need, L.gamma)*exp(-2*L.lam*L.gamma*q0[p])); w[s] = u; q0[p] += u*L.h; q[p] += g*q[s] } }
  func events() { let T = top, dt = L.dt
    for s in 0..<T where on[s] != 0 { 
      switch doing[s] {
      case 1: x[s] -= dt/L.close; if x[s] <= 0 { x[s] = 0; if kids[s] == 0 && P > 1 && s != root { death(s) } else { doing[s] = 0 } }
      case 2: x[s] -= dt/L.close; if x[s] <= 0 { succeed(Int(mum[s]), s) }
      default: if x[s] < 1 { x[s] = min(1, x[s]+dt/L.open) }
        if kids[s] == 0 { if P > 1 && s != root { let m = a[s].n+d[s].n; if (m < L.qd && clock[s] > 1) || (clock[s] > 2*L.L && L.noAge == 0) { doing[s] = 1 } } }
        else if clock[s] > 2*L.L && shaded[s] == 0 && mark[s] != 2 && L.noAge == 0 { let g = Int(yng[s]); if kids[g] == 0 && doing[g] == 0 { doing[g] = 2 } } } }
    for s in 0..<T where on[s] != 0 && doing[s] == 0 && shaded[s] == 0 && mark[s] != 2 && a[s].n >= L.qb && t-last[s] >= L.rest && (kids[s] > 0 || s == root || R[s] >= L.m) && (kids[s] == 0 || doing[Int(yng[s])] != 2) && Int(deg[s]) < ADJ-8 { birth(s) } }
  func step() { inside(L.dt/2); hunger(); links(L.dt/2); inside(L.dt/2); t += L.dt; events(); survey() }

  /// Summed afresh from the organs (compensated).
  func total() -> (all: Double, living: Double) { var s = 0.0, e = 0.0, l = 0.0; for k in 0..<top where on[k] != 0 { let x = a[k].n; l += x; let y = x + d[k].n - e, z = s + y; e = (z - s) - y; s = z }; return (s, l) }
  func connected() -> Bool { var seen = [Bool](repeating: false, count: top), q = [root]; seen[root] = true; var c = 0; while let s = q.popLast() { c += 1; for k in 0..<Int(deg[s]) { let l = Int(adj[s*ADJ+k]), o = Int(li[l] == Int32(s) ? lj[l] : li[l]); if !seen[o] { seen[o] = true; q.append(o) } } }; return c == P } 
}
/// A tip on its own, slow start: intervals from 1 e-fold down to h. Returns the angles.
func settle(_ L: Law, _ seed: UInt64, _ count: Int) -> [Double] { var g = Rng(seed), T: [Double] = [], A: [Double] = [], t = 0.0, wait = 1.0; let w2 = 2*L.h, z1 = -(1-L.lam*L.lam).squareRoot()/L.lam
  for i in 0..<count { let from = max(0, i-40); func sum(_ th: Double) -> Double { let c = cos(th), s = sin(th); var v = 0.0; for k in from..<i { let r = exp(L.lam*(t-T[k])), x = c-r*cos(A[k]), y = s-r*sin(A[k]), dz = z1*(r-1), d2 = x*x+y*y+dz*dz, cc = (d2-w2*(1+r*r))/(2*w2*r), q = 2/max(1+cc,0.02); v += q*q }; return v }
    var best = 0.0, low = Double.infinity; for k in 0..<240 { let th = Double(k)/240*2 * .pi, v = sum(th); if v < low { low = v; best = th } }; var a = best-0.03, b = best+0.03; for _ in 0..<20 { let c = a+(b-a)*0.381966, d = a+(b-a)*0.618034; if sum(c) < sum(d) { b = d } else { a = c } }
    A.append((a+b)/2 + (i == 0 ? 1 : 0.01)*(2*g.u()-1)); T.append(t); t += wait; wait = L.h+(wait-L.h)*0.96 }
  return A }

// The whole state as bytes: laws, scalars, organs, links, free places, order of the links in each colour, chance. A body that is saved and loaded goes on bit for bit as it would have.
extension Organism {
  func save(_ path: String) { var o = Data(); func put<T>(_ v: T) { withUnsafeBytes(of: v) { o.append(contentsOf: $0) } }; func many<T>(_ p: UnsafeMutablePointer<T>, _ n: Int) { o.append(UnsafeBufferPointer(start: p, count: n)) }; func list(_ v: [Int32]) { put(v.count); v.withUnsafeBufferPointer { o.append($0) } }
    put(UInt64(0x4f4e45_0006)); put(Law.names.count); for (_,k) in Law.names { put(L[keyPath: k]) }; put(rng.s); for v in [top,ltop,P,E,Int(next),births,deaths,heirs,root] { put(v) }; for v in [t,woke,died] { put(v) }
    many(a,top); many(d,top); many(own,top); for p in [clock,C_,last,bt,x,w,e,R,q,q0,f] { many(p,top) }; many(n,top); many(ax,top); for p in [mum,eld,yng,up,dn,kids,deg,born,lib,nth,made] { many(p,top) }; many(id,top); for p in [on,shaded,doing] { many(p,top) }; many(adj,top*ADJ); many(con,top*4)
    for p in [li,lj,lc,lp] { many(p,ltop) }; many(lu,ltop); many(lt,ltop); for p in [lf,ld,lsum,lturn] { many(p,ltop) }; list(free); list(lfree); put(col.count); for c in col { list(c) }; try! o.write(to: URL(fileURLWithPath: path)) }
  static func load(_ path: String) -> Organism { let o = try! Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe); var at = 0; func get<T>(_ z: T.Type) -> T { let v = o.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) }; at += MemoryLayout<T>.size; return v }; func many<T>(_ p: UnsafeMutablePointer<T>, _ n: Int) { let z = n*MemoryLayout<T>.stride; o.withUnsafeBytes { UnsafeMutableRawPointer(p).copyMemory(from: $0.baseAddress!+at, byteCount: z) }; at += z }; func list() -> [Int32] { let n = get(Int.self); if n == 0 { return [] }; var v = [Int32](repeating: 0, count: n); v.withUnsafeMutableBufferPointer { many($0.baseAddress!, n) }; return v }
    precondition(get(UInt64.self) == 0x4f4e45_0006, "not a body of this kind"); var L = Law(); let k = get(Int.self); precondition(k == Law.names.count); for i in 0..<k { L[keyPath: Law.names[i].1] = get(Double.self) }; let b = Organism(L, empty: true); b.rng.s = get(UInt64.self); b.top = get(Int.self); b.ltop = get(Int.self); b.P = get(Int.self); b.E = get(Int.self); b.next = Int64(get(Int.self)); b.births = get(Int.self); b.deaths = get(Int.self); b.heirs = get(Int.self); b.root = get(Int.self); b.t = get(Double.self); b.woke = get(Double.self); b.died = get(Double.self); let top = b.top, ltop = b.ltop
    many(b.a,top); many(b.d,top); many(b.own,top); for p in [b.clock,b.C_,b.last,b.bt,b.x,b.w,b.e,b.R,b.q,b.q0,b.f] { many(p,top) }; many(b.n,top); many(b.ax,top); for p in [b.mum,b.eld,b.yng,b.up,b.dn,b.kids,b.deg,b.born,b.lib,b.nth,b.made] { many(p,top) }; many(b.id,top); for p in [b.on,b.shaded,b.doing] { many(p,top) }; many(b.adj,top*ADJ); many(b.con,top*4)
    for p in [b.li,b.lj,b.lc,b.lp] { many(p,ltop) }; many(b.lu,ltop); many(b.lt,ltop); for p in [b.lf,b.ld,b.lsum,b.lturn] { many(p,ltop) }; b.free = list(); b.lfree = list(); let c = get(Int.self); b.col = (0..<c).map { _ in list() }; b.survey(); return b }
  /// A number for the whole living state, to compare two bodies bit for bit.
  var print64: UInt64 { var h: UInt64 = 1469598103934665603; for o in order { let s = Int(o); for v in [a[s].r,a[s].i,d[s].r,d[s].i,clock[s],w[s],f[s]] { h = (h ^ v.bitPattern) &* 1099511628211 } }; return h }
}
