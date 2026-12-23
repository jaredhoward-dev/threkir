"""Pilot exercise animations, drawn from joint angles. Original poses and drawing code.
Segment lengths are fractions of body height (Drillis and Contini, as tabulated by Winter)."""
import json, math, os, subprocess, sys, time
OUT=os.path.dirname(os.path.abspath(__file__)); W,H=320,200
TOK={'accent':'#ff00a1','soft':'#ff00a2','muted':'#ff00a3','surface':'#ff00a4','tint':'#ff00a5'}
THEME={'dark':dict(bg='#1C1A24',ink='#F3F1F7',accent='#F08A5D',soft='#3A2B28',muted='#6B6579',surface='#121117',tint='#24212E'),
       'light':dict(bg='#FFFFFF',ink='#1A1722',accent='#C24E24',soft='#F9EDE9',muted='#B0AAC0',surface='#FFFFFF',tint='#ECE9F1')}
P=lambda o,l,a:(o[0]+l*math.cos(math.radians(a)),o[1]+l*math.sin(math.radians(a)))
ease=lambda t:t*t*(3-2*t)
lerp=lambda a,b,t:a+(b-a)*t
def tween(keys,t):
    for (t0,v0),(t1,v1) in zip(keys,keys[1:]):
        if t0<=t<=t1: return lerp(v0,v1,ease((t-t0)/(t1-t0)) if t1>t0 else 0)
    return keys[-1][1]
def ik(a,b,l1,l2,sign):
    """Middle joint of a two-part limb from a to b."""
    dx,dy=b[0]-a[0],b[1]-a[1]; d=min(math.hypot(dx,dy),l1+l2-.01)
    ang=math.degrees(math.atan2(dy,dx)); c=math.degrees(math.acos(max(-1,min(1,(l1*l1+d*d-l2*l2)/(2*l1*d)))))
    return P(a,l1,ang+sign*c)
seg=lambda w,c,*pts:dict(w=w,c=c,pts=pts)
limb=lambda *s:dict(limb=list(s))   # segments outlined together, so no seam shows at a joint

# ---- McGill curl-up: on the back, one knee bent, hands under the low back,
# head and shoulders leave the mat together a few centimetres.
CURL=dict(dur=6.0,key=3.0,lift=[(0,0),(.12,0),(.30,1),(.72,1),(.90,0),(1,0)])
def curl(t):
    b=238; fl=166; th=.245*b; sh=.246*b; ua=.186*b; fa=.146*b
    k=tween(CURL['lift'],t); a=7*k                        # thorax turns 7 degrees (the head rises about 8 cm on an adult); the pelvis and low back never move
    hip=(172,fl-13); waist=(hip[0]-.125*b,hip[1]-3.5)
    chest=P(waist,.163*b,180+a); neck=P(chest,.045*b,180+a); head=P(chest,.115*b,180+a*1.05)
    heelF=(hip[0]+th+sh-2,fl-6); ankN=(hip[0]+.34*b,fl-9)
    kneeN=ik(hip,ankN,th,sh,-1)
    hand=(waist[0]+1,fl-3.5); elb=ik(chest,hand,ua*.62,fa*.80,-1)  # elbow points at the viewer, so both parts look shorter
    kneeF=((hip[0]+heelF[0])/2,(hip[1]+heelF[1])/2)
    return dict(scene='mat',floor=fl,parts=[
        seg(15,'muted',hip,kneeF),seg(11,'muted',kneeF,heelF),seg(8,'muted',heelF,(heelF[0]+3,fl-24)),
        seg(24,'accent',hip,waist,chest),seg(11,'ink',chest,neck),dict(head=head,r=.062*b),
        limb(seg(16,'ink',hip,kneeN),seg(12,'ink',kneeN,ankN),seg(8,'ink',(ankN[0]-2,fl-4.5),(ankN[0]+22,fl-4.5))),
        limb(seg(10,'ink',(chest[0]+2,chest[1]+1),elb),seg(8.5,'ink',elb,(hand[0]-6,hand[1])),seg(6.5,'ink',(hand[0]-6,hand[1]),(hand[0]+9,hand[1])))])

# ---- Leg swings, front to back: side view, wall beside you, one hand on it.
FB=dict(dur=2.6,key=0.0)
def fb(t):
    b=166; fl=186; th=.245*b; sh=.246*b
    s=math.cos(2*math.pi*t)                               # 1 = front, -1 = back
    a=40*s if s>0 else 22*s                               # the hip reaches less far back
    hip=(158,fl-6-th-sh+1); chest=P(hip,.288*b,-90); head=P(chest,.120*b,-88)
    knF=P(hip,th,90); anF=P(knF,sh,90)
    kn=P(hip,th,90-a); bend=10+(14*-s if s<0 else 0)+14*(1-abs(s))**1.5; an=P(kn,sh,90-a+bend)
    toe=P(an,18,-a+4)
    wall=(chest[0]+46,chest[1]+8); eF=ik(chest,wall,.186*b,.146*b,1)
    handN=(hip[0]-3,hip[1]-1); eN=P(chest,.186*b,102)
    hp=P(eN,.146*b,70)
    return dict(scene='wallbeside',floor=fl,parts=[
        seg(8,'muted',chest,eF,wall),seg(8,'muted',(wall[0]+1,wall[1]-5),(wall[0]+1,wall[1]+3)),
        seg(13,'muted',hip,knF),seg(10,'muted',knF,anF),seg(7,'muted',(anF[0]-3,fl-3.5),(anF[0]+16,fl-3.5)),
        seg(21,'accent',hip,chest),seg(9,'ink',chest,P(chest,.05*b,-90)),dict(head=head,r=.064*b),
        limb(seg(13.5,'ink',hip,kn),seg(10.5,'ink',kn,an),seg(7,'ink',an,toe)),
        limb(seg(8.5,'ink',chest,eN),seg(7.5,'ink',eN,hp))])

# ---- Leg swings, side to side: seen from behind, both hands on the wall in front.
SS=dict(dur=2.6,key=0.0)
def ss(t):
    b=166; fl=186; th=.245*b; sh=.246*b
    s=math.cos(2*math.pi*t); a=38*s if s>0 else 24*s     # out to the side, then across the body
    cx=156; hy=fl-6-th-sh+1; hl=(cx-7.5,hy); hr=(cx+7.5,hy)
    cy=hy-.288*b; sl=(cx-19,cy+3); sr=(cx+19,cy+3)
    knS=P(hl,th,90); anS=P(knS,sh,90)
    kn=P(hr,th,90-a); up=7*(1-abs(s))**1.5; kn=P(hr,th-up,90-a); an=P(kn,sh-up,90-a+3*s); toe=P(an,5,90-a*.8)   # the knee bends towards the wall, so the leg looks shorter
    lift=0 if s>0 else 0
    parts=[limb(seg(13.5,'ink',hr,kn),seg(10.5,'ink',kn,an),seg(8,'ink',an,toe))]
    stand=[seg(13,'muted',hl,knS),seg(10,'muted',knS,anS),seg(8,'muted',(anS[0]-3,fl-4),(anS[0]+3,fl-4))]
    arms=[]
    for sgn,o in ((-1,sl),(1,sr)):
        hnd=(o[0]+sgn*6,cy-10); el=(o[0]+sgn*14,cy+17)
        arms+=[limb(seg(8.5,'ink',o,el),seg(7.5,'ink',el,hnd))]
    return dict(scene='wallfront',floor=fl,parts=arms+parts+stand+[
        limb(seg(18,'accent',(cx-5,hy-1),(cx-10,cy+9)),seg(18,'accent',(cx+5,hy-1),(cx+10,cy+9)),seg(18,'accent',(cx,hy-1),(cx,cy+9)),seg(12,'accent',(cx-14,cy+5),(cx+14,cy+5))),
        seg(9,'ink',(cx,cy+2),(cx,cy-6)),dict(head=(cx,cy-.115*b),r=.064*b)])
EX={'curl-up':(curl,CURL),'leg-swings-front-back':(fb,FB),'leg-swings-side':(ss,SS)}

f=lambda v:f'{v:.1f}'.rstrip('0').rstrip('.')
def scene(d):
    fl=d['floor']; k=d['scene']
    if k=='mat': return f'<rect x="18" y="{fl}" width="284" height="9" rx="4.5" fill="#ff00a5" stroke="#ff00a3" stroke-width="1.5"/>'
    floor=f'<path d="M20 {fl}H300" stroke="#ff00a3" stroke-width="3"/>'
    if k=='wallbeside': return f'<rect x="60" y="10" width="200" height="{fl-10}" rx="6" fill="#ff00a5" stroke="#ff00a3" stroke-width="1.5"/>'+floor
    return f'<rect x="60" y="10" width="200" height="{fl-10}" rx="6" fill="#ff00a5" stroke="#ff00a3" stroke-width="1.5"/>'+floor
col=lambda c:'currentColor' if c=='ink' else TOK[c]
dpath=lambda pts:'M'+'L'.join(f(x)+' '+f(y) for x,y in pts)
OUTL=3.0
def svg(name,t=None,samples=16):
    fn,m=EX[name]; key=fn((t if t is not None else m['key']/m['dur'])%1.0)
    ts=[i/samples for i in range(samples+1)]
    if name=='curl-up': ts=[0,.12,.165,.21,.255,.30,.72,.765,.81,.855,.90,1]
    fr=[fn(x) for x in ts] if t is None else None
    an=lambda attr,vals:'' if t is not None or len(set(vals))==1 else f'<animate attributeName="{attr}" dur="{m["dur"]}s" repeatCount="indefinite" values="{";".join(vals)}"'+(f' keyTimes="{";".join(f"{x:g}" for x in ts)}"' if name=='curl-up' else '')+'/>'
    out=[scene(key)]
    def stroke(get,p,w,c):
        v=[dpath(get(x)['pts']) for x in fr] if fr else []
        return f'<path d="{dpath(p["pts"])}" stroke="{c}" stroke-width="{f(w)}">{an("d",v)}</path>'
    for i,p in enumerate(key['parts']):
        if 'head' in p:
            g=lambda j:[f(x['parts'][i]['head'][j]) for x in fr] if fr else []
            out.append(f'<circle cx="{f(p["head"][0])}" cy="{f(p["head"][1])}" r="{f(p["r"])}" fill="currentColor">{an("cx",g(0))}{an("cy",g(1))}</circle>'); continue
        items=[(lambda x,i=i,k=k:x['parts'][i]['limb'][k],q) for k,q in enumerate(p['limb'])] if 'limb' in p else [(lambda x,i=i:x['parts'][i],p)]
        out+=[stroke(g,q,q['w']+OUTL,'#ff00a4') for g,q in items if q['c']!='muted']+[stroke(g,q,q['w'],col(q['c'])) for g,q in items]
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" fill="none" stroke-linecap="round" stroke-linejoin="round">'+''.join(out)+'</svg>'
def paint(s,th):
    c=THEME[th]
    for k,v in TOK.items(): s=s.replace(v,c[k])
    return s.replace('currentColor',c['ink']).replace('fill="none"',f'fill="none" style="background:{c["bg"]}"',1).replace('stroke-linejoin="round">',f'stroke-linejoin="round"><rect width="{W}" height="{H}" fill="{c["bg"]}"/>',1)
def raster(jobs,w=640):
    cmd=''
    for s,p in jobs:
        q=p[:-4]+'.src.svg'; open(q,'w').write(s)
        cmd+=f'file-open:{q};export-type:png;export-width:{w};export-filename:{p};export-do;file-close\n'
    subprocess.run(['inkscape','--shell'],input=(cmd+'quit\n').encode(),check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    for _,p in jobs: os.remove(p[:-4]+'.src.svg')
if __name__=='__main__':
    rep={}
    for name,(fn,m) in EX.items():
        t0=time.time(); a=svg(name); open(f'{OUT}/{name}.svg','w').write(a)
        page=''.join(f'<div style="background:{THEME[t]["bg"]};color:{THEME[t]["ink"]};padding:24px;display:inline-block;width:46%">{paint(a,t)}</div>' for t in THEME)
        open(f'{OUT}/{name}-preview.html','w').write(f'<!doctype html><meta charset=utf-8><title>{name}</title>{page}')
        n=int(m['dur']*15); fd=f'{OUT}/frames-{name}'; os.makedirs(fd,exist_ok=True)
        raster([(paint(svg(name,i/n),'dark'),f'{fd}/{i:03d}.png') for i in range(n)]+[(paint(svg(name,m['key']/m['dur']),'light'),f'{OUT}/{name}-light.png')])
        subprocess.run(['ffmpeg','-y','-loglevel','error','-framerate','15','-i',f'{fd}/%03d.png','-loop','0','-c:v','libwebp','-quality','75',f'{OUT}/{name}.webp'],check=True)
        subprocess.run(['ffmpeg','-y','-loglevel','error','-framerate','15','-i',f'{fd}/%03d.png','-vf','split[a][b];[a]palettegen[p];[b][p]paletteuse',f'{OUT}/{name}.gif'],check=True)
        pick=[round(i*n/6)%n for i in range(6)]
        subprocess.run(['magick','montage',*[f'{fd}/{i:03d}.png' for i in pick],'-tile','3x2','-geometry','480x+6+6','-background','#444',f'{OUT}/{name}-sheet.png'],check=True)
        gz=len(__import__('gzip').compress(a.encode()))
        rep[name]=dict(svg=len(a),svg_gz=gz,webp=os.path.getsize(f'{OUT}/{name}.webp'),gif=os.path.getsize(f'{OUT}/{name}.gif'),render_s=round(time.time()-t0,1))
    print(json.dumps(rep,indent=1))
