# rail.py : makes a calm camera from the first run: for each picture the middle of the body and the distance from which all of it is seen, smoothed over time (looking ahead as well as back)
import math
R=[l.split() for l in open('work/rail.txt') if l.startswith('rail')]
V=[[float(r[2]),float(r[3]),float(r[4]),math.log(float(r[5])),math.log(float(r[11]))] for r in R]; n=len(V)
def smooth(a,s):
    o=[]
    for i in range(n):
        w=t=0
        for k in range(-3*s,3*s+1):
            j=i+k; q=math.exp(-.5*(k/s)**2)
            v=a[j] if 0<=j<n else (2*a[0]-a[-j] if j<0 else 2*a[-1]-a[2*n-2-j]); w+=q; t+=q*v
        o.append(t/w)
    return o
C=[smooth([v[k] for v in V],22) for k in range(5)]
need=[V[i][3]-C[3][i]+max(abs(V[i][k]-C[k][i]) for k in range(3))*2.4/math.exp(C[3][i])for i in range(n)]
print("the body needs at most",round(math.exp(max(need)),3),"times the smooth distance")
gap=1.08
with open('work/raily.txt','w') as f:
    for i in range(n): f.write("%f %f %f %f %f\n"%(C[0][i],C[1][i],C[2][i],math.exp(C[3][i])*gap,math.exp(C[4][i])))
