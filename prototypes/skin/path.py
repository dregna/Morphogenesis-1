# path.py way "to" start end "middle" : turns a clear way through the body (./run way) into a calm flight: slow start, slow end, always looking where it goes, at last into the room
import sys, math
P=[list(map(float,l.split()))[:3] for l in open(sys.argv[1])]; to=list(map(float,sys.argv[2].split(','))); A,B=float(sys.argv[3]),float(sys.argv[4]); mid=list(map(float,sys.argv[5].split(',')))   # first it looks at the middle of the body
def smooth(P,s):
    n=len(P); o=[]
    for i in range(n):
        w=0; t=[0]*3; m=min(3*s,i,n-1-i)
        for k in range(-m,m+1):
            q=math.exp(-.5*(k/s)**2); w+=q; t=[t[c]+q*P[i+k][c] for c in range(3)]
        o.append([x/w for x in t])
    return o
P=smooth(P,6); L=[0]
for a,b in zip(P,P[1:]): L.append(L[-1]+math.dist(a,b))
def at(l):
    l=max(0,min(L[-1],l)); i=0
    while i<len(L)-2 and L[i+1]<l: i+=1
    u=(l-L[i])/(L[i+1]-L[i]); return [P[i][c]+(P[i+1][c]-P[i][c])*u for c in range(3)]
N=80; E=[]; T=[]
for i in range(N+1):
    u=i/N; s=1-(1-u)**1.8; s=s*(3*u-3*u*u+u**3 if u<1 else 1)**.35    # most of the way early (it is far), then slower and slower among the folds
    l=L[-1]*s; e=at(l); v=max(0,min(1,(s-.45)/.5)); v=v*v*(3-2*v); g=max(0,min(1,(u-.12)/.33)); g=g*g*(3-2*g); a=[mid[c]+(at(L[-1])[c]-mid[c])*g for c in range(3)]; E.append(e); T.append([a[c]+(to[c]-a[c])*v for c in range(3)])
T=smooth(T,5); E=smooth(E,3)
for i in range(N+1): print("%.3f %.3f %.3f %.3f %.3f %.3f %.3f"%(A+(B-A)*i/N,*E[i],*T[i]))
