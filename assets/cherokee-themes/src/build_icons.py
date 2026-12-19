
import math, json, os, io
import cairosvg
from PIL import Image
B='/workspace/ammonite-cherokee-art/'
pal=json.load(open(B+'palette/clans-palette.json'))
CL=pal['clans']
def png(svg,w,h=None):
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=svg.encode(),output_width=w,output_height=h or w))).convert('RGBA')
def star(cx,cy,R,r=None,rot=-90):
    r=r or R*0.45; pts=[]
    for i in range(14):
        a=math.radians(rot+i*360/14); rr=R if i%2==0 else r
        pts.append('%.2f,%.2f'%(cx+rr*math.cos(a),cy+rr*math.sin(a)))
    return 'M'+' L'.join(pts)+' Z'
# ---------- ammonite shell ----------
K=1.75; b=math.log(K)/(2*math.pi)
def R(t): return math.exp(b*t)
def P(t,s,cx,cy,rot): rr=R(t)*s; return (cx+rr*math.cos(t+rot), cy-rr*math.sin(t+rot))
def shell_svg(cx,cy,size,rot=0.6,outline='#5A3510',hi='#FFE3A3',grad=('#F6CD78','#D9993A','#8E5518'),gid='sg',star_fill='#F5F0E8'):
    s=size
    # bbox correction: compute outline, shift so bbox centered at cx,cy
    out=[P(-2*math.pi+2*math.pi*i/240,s,0,0,rot) for i in range(241)]
    xs=[p[0] for p in out]; ys=[p[1] for p in out]
    dx=cx-(min(xs)+max(xs))/2; dy=cy-(min(ys)+max(ys))/2
    ox,oy=dx,dy
    o=[(x+dx,y+dy) for x,y in out]
    d='M'+' L'.join('%.2f,%.2f'%p for p in o)+' Z'
    svg=f'<defs><radialGradient id="{gid}" cx="{ox:.1f}" cy="{oy:.1f}" r="{s*1.05:.1f}" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="{grad[0]}"/><stop offset="0.55" stop-color="{grad[1]}"/><stop offset="1" stop-color="{grad[2]}"/></radialGradient></defs>'
    svg+=f'<path d="{d}" fill="url(#{gid})" stroke="{outline}" stroke-width="{s*0.022:.2f}" stroke-linejoin="round"/>'
    # ribs
    t0=-9*math.pi
    n=int(4.5*24)
    for i in range(n+1):
        t=t0+2*math.pi+ (0-(t0+2*math.pi))*i/n
        a=P(t-2*math.pi,s,ox,oy,rot); c=P(t,s,ox,oy,rot)
        m=P(t-math.pi*0.9,s*1.0,ox,oy,rot)  # unused
        mx=(a[0]+c[0])/2; my=(a[1]+c[1])/2
        # bend rib slightly forward
        ang=t+rot+math.pi/2; bend=R(t)*s*0.05
        qx=mx+bend*math.cos(ang); qy=my-bend*math.sin(ang)
        w=max(0.6,R(t)*s*0.012)
        svg+=f'<path d="M{a[0]:.2f},{a[1]:.2f} Q{qx:.2f},{qy:.2f} {c[0]:.2f},{c[1]:.2f}" stroke="{outline}" stroke-opacity="0.45" stroke-width="{w:.2f}" fill="none" stroke-linecap="round"/>'
    # whorl seam spiral (inner whorls)
    sp=[P(t0+(-2*math.pi-t0)*i/400,s,ox,oy,rot) for i in range(401)]
    dd='M'+' L'.join('%.2f,%.2f'%p for p in sp)
    svg+=f'<path d="{dd}" stroke="{outline}" stroke-width="{s*0.03:.2f}" fill="none" stroke-linecap="round"/>'
    sp2=[P(t0+(-2*math.pi-t0)*i/400,s*1.02,ox,oy,rot) for i in range(401)]
    svg+=f'<path d="M'+' L'.join('%.2f,%.2f'%p for p in sp2)+f'" stroke="{hi}" stroke-opacity="0.5" stroke-width="{s*0.01:.2f}" fill="none"/>'
    c0=(ox,oy)
    svg+=f'<path d="{star(c0[0],c0[1],s*0.085)}" fill="{star_fill}" stroke="{outline}" stroke-width="{s*0.008:.2f}"/>'
    return svg
def diamond(cx,cy,hw,hh,angle,fill,extra=''):
    ca,sa=math.cos(angle),math.sin(angle)
    pts=[(0,-hh),(hw,0),(0,hh),(-hw,0)]
    q=[(cx+x*ca-y*sa, cy+x*sa+y*ca) for x,y in pts]
    return f'<path d="M'+' L'.join('%.2f,%.2f'%p for p in q)+f' Z" fill="{fill}" {extra}/>'
def emblem_svg(colors, cardinal=True, S=1024):
    c=S/2
    g=f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">'
    g+=f'<defs><radialGradient id="bg" cx="{c}" cy="{c*0.8}" r="{S*0.5}" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="#2E2A33"/><stop offset="1" stop-color="#18161A"/></radialGradient></defs>'
    g+=f'<circle cx="{c}" cy="{c}" r="{S*0.47}" fill="#6E2A1C"/>'
    g+=f'<circle cx="{c}" cy="{c}" r="{S*0.455}" fill="#2A1F1A"/>'
    N=28; rr=S*0.425
    for i in range(N):
        a=2*math.pi*i/N - math.pi/2
        x=c+rr*math.cos(a); y=c+rr*math.sin(a)
        col=colors[i%len(colors)]
        if cardinal and i%7==0: col='#F5F0E8'
        g+=diamond(x,y,S*0.026,S*0.04,a+math.pi/2,col)
    g+=f'<circle cx="{c}" cy="{c}" r="{S*0.385}" fill="url(#bg)" stroke="#C98A2B" stroke-opacity="0.6" stroke-width="{S*0.006}"/>'
    g+=shell_svg(c,c,S*0.34)
    return g+'</svg>'
os.makedirs(B+'icons/hicolor',exist_ok=True); os.makedirs(B+'branding',exist_ok=True)
app=emblem_svg(['#B5452B','#EAE2D4','#B5452B','#8E3A22'])
open(B+'icons/com.webaugur.Ammonite.svg','w').write(app)
png(app,1024).save(B+'icons/com.webaugur.Ammonite.png')
for n in (16,24,32,48,64,128,256,512):
    d=B+f'icons/hicolor/{n}x{n}/apps'; os.makedirs(d,exist_ok=True)
    png(app,n).save(d+'/com.webaugur.Ammonite.png')
os.makedirs(B+'icons/hicolor/scalable/apps',exist_ok=True); open(B+'icons/hicolor/scalable/apps/com.webaugur.Ammonite.svg','w').write(app)
clancols=[c['color'] for c in CL]
osl=emblem_svg(clancols,cardinal=False)
open(B+'branding/ammonite-os-logo.svg','w').write(osl)
png(osl,1024).save(B+'branding/ammonite-os-logo.png'); png(osl,256).save(B+'branding/ammonite-os-logo-256.png')
# ---------- symbolic ----------
def symbolic(fill='#241f31'):
    s=7.3; rot=0.6
    out=[P(-2*math.pi+2*math.pi*i/160,s,0,0,rot) for i in range(161)]
    xs=[p[0] for p in out]; ys=[p[1] for p in out]
    dx=8-(min(xs)+max(xs))/2; dy=8-(min(ys)+max(ys))/2
    d='M'+' L'.join('%.3f,%.3f'%(x+dx,y+dy) for x,y in out)+' Z'
    # groove strip along inner seam from t=-4.6pi to -2pi
    ta,tb=-5.6*math.pi,-2*math.pi; w=0.6
    pts=[]
    for i in range(121):
        t=ta+(tb-ta)*i/120; rr=R(t)*s; ww=w*min(1,(t-ta)/(1.2*math.pi)+0.35)
        pts.append((dx+(rr+ww/2)*math.cos(t+rot), dy-(rr+ww/2)*math.sin(t+rot)))
    back=[]
    for i in range(121):
        t=ta+(tb-ta)*i/120; rr=R(t)*s; ww=w*min(1,(t-ta)/(1.2*math.pi)+0.35)
        back.append((dx+(rr-ww/2)*math.cos(t+rot), dy-(rr-ww/2)*math.sin(t+rot)))
    g='M'+' L'.join('%.3f,%.3f'%p for p in pts+back[::-1])+' Z'
    st=star(dx,dy,1.1,0.5)
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16"><path fill="{fill}" fill-rule="evenodd" d="{d} {g} {st}"/></svg>'
sym=symbolic()
open(B+'icons/com.webaugur.Ammonite-symbolic.svg','w').write(sym)
os.makedirs(B+'icons/hicolor/symbolic/apps',exist_ok=True); open(B+'icons/hicolor/symbolic/apps/com.webaugur.Ammonite-symbolic.svg','w').write(sym)
for n in (16,32,64): png(sym,n).save(B+f'icons/com.webaugur.Ammonite-symbolic-{n}.png')
# ---------- folder icon theme ----------
def weave(y0,h,x0,x1,band,dia):
    s=f'<rect x="{x0}" y="{y0}" width="{x1-x0}" height="{h}" fill="{band}"/>'
    n=int((x1-x0)/5)
    for i in range(n+1):
        cx=x0+2.5+i*5
        s+=diamond(cx,y0+h/2,2.1,h/2-0.6,0,dia)
    return s
GLY={
 'documents': lambda m: f'<path d="M26 31h10l4 4v12H26z" fill="{m}"/><path d="M28.5 38h9M28.5 41h9M28.5 44h6" stroke-width="1.2" stroke="BANDC"/>',
 'downloads': lambda m: f'<path d="M30 30h4v8h4l-6 7-6-7h4z" fill="{m}"/><rect x="25" y="46" width="14" height="2" rx="1" fill="{m}"/>',
 'pictures': lambda m: f'<circle cx="37" cy="33" r="2.6" fill="{m}"/><path d="M22 47l7-9 4 5 3-3 6 7z" fill="{m}"/>',
 'music': lambda m: f'<path d="M30 31l10-2v12.5a3 3 0 1 1-2-2.8V33l-6 1.2v9.3a3 3 0 1 1-2-2.8z" fill="{m}"/>',
 'videos': lambda m: f'<rect x="23" y="31" width="18" height="14" rx="2" fill="{m}"/><path d="M30 34.5v7l5.5-3.5z" fill="BANDC"/>',
 'home': lambda m: f'<path d="M32 29l10 8h-3v9h-5v-6h-4v6h-5v-9h-3z" fill="{m}"/>',
 'desktop': lambda m: f'<rect x="22" y="30" width="20" height="13" rx="1.5" fill="{m}"/><rect x="24" y="32" width="16" height="9" fill="BANDC"/><path d="M29 44h6l1 3h-8z" fill="{m}"/>',
 'star': lambda m: f'<path d="{star(32,38,6.5,3)}" fill="{m}" fill-opacity="0.8"/>',
}
def folder(main,dark,light,band,dia,mark,glyph='star',opened=False,gid='f'):
    s='<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">'
    s+=f'<defs><linearGradient id="{gid}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{light}"/><stop offset="1" stop-color="{main}"/></linearGradient>'
    if opened: s+=f'<clipPath id="{gid}c"><path d="M11 28h50l-6 28H5z"/></clipPath></defs>'
    else: s+=f'<clipPath id="{gid}c"><rect x="4" y="22" width="56" height="34" rx="2.5"/></clipPath></defs>'
    s+=f'<path d="M6.5 10h16l4 4.5h31a2.5 2.5 0 0 1 2.5 2.5v37a2.5 2.5 0 0 1-2.5 2.5h-51A2.5 2.5 0 0 1 4 54V12.5A2.5 2.5 0 0 1 6.5 10z" fill="{dark}"/>'
    s+='<rect x="8" y="17" width="48" height="30" rx="1" fill="#FBF8F2"/><rect x="8" y="17" width="48" height="30" rx="1" fill="#000" fill-opacity="0.06"/>' if not opened else '<path d="M9 16h44l2 14H11z" fill="#FBF8F2"/>'
    if opened:
        s+=f'<path d="M11 28h50l-6 28H5z" fill="url(#{gid})"/>'
    else:
        s+=f'<rect x="4" y="22" width="56" height="34" rx="2.5" fill="url(#{gid})"/><rect x="4" y="22" width="56" height="1.2" fill="#FFFFFF" fill-opacity="0.35"/>'
    s+=f'<g clip-path="url(#{gid}c)">'+weave(50,6,0,66,band,dia)+'</g>'
    if not opened: s+=GLY[glyph](mark).replace('BANDC',main)
    else: s+=f'<path d="{star(34,39,6,2.8)}" fill="{mark}" fill-opacity="0.8"/>'
    return s+'</svg>'
def basket(full=False):
    s='<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64"><defs><clipPath id="bk"><path d="M10 22h44l-5 36H15z"/></clipPath></defs>'
    if full:
        s+='<path d="M16 20c-1-6 6-9 9-6 2-6 10-6 12-1 4-3 11 0 10 7z" fill="#F5F0E8" stroke="#BDB2A0" stroke-width="1"/><path d="M22 15l4 3M34 12l-1 5M41 15l-3 3" stroke="#BDB2A0" stroke-width="1"/>'
    s+='<path d="M10 22h44l-5 36H15z" fill="#C9A66B"/><g clip-path="url(#bk)">'
    for i in range(-10,20):
        x=i*5
        s+=f'<path d="M{x} 22l36 36" stroke="#8A5A2B" stroke-width="2.2"/>'
        s+=f'<path d="M{x+40} 22l-36 36" stroke="#8E3A22" stroke-width="1.4" stroke-opacity="0.85"/>'
    s+='<rect x="0" y="36" width="64" height="5" fill="#5A3510" fill-opacity="0.85"/>'
    for i in range(14): s+=diamond(7+i*4.2,38.5,1.6,2,0,'#EAE2D4')
    s+='</g><rect x="8" y="19" width="48" height="5" rx="2.5" fill="#6E4520"/><rect x="8" y="19" width="48" height="1.4" rx="0.7" fill="#E0C48E" fill-opacity="0.7"/></svg>'
    return s
def drive():
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64"><defs><linearGradient id="dg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#4A4650"/><stop offset="1" stop-color="#222024"/></linearGradient></defs>'
     '<rect x="6" y="18" width="52" height="30" rx="4" fill="url(#dg)"/><rect x="6" y="18" width="52" height="1.5" rx="0.75" fill="#fff" fill-opacity="0.25"/>'
     +'<g>'+''.join(diamond(12+i*4.4,41,1.5,2,0,'#B5452B' if i%2==0 else '#C98A2B') for i in range(7))+'</g>'
     f'<path d="{star(49,40,3.2,1.5)}" fill="#F0C070"/><rect x="10" y="23" width="44" height="2" rx="1" fill="#000" fill-opacity="0.35"/></svg>')
BASE=dict(main='#D99A3A',dark='#A8661E',light='#F0C070',band='#8E3A22',dia='#EAE2D4',mark='#FFF6E4')
def shade(h,f):
    h=h.lstrip('#'); r,g,b=[int(h[i:i+2],16) for i in (0,2,4)]
    if f<1: return '#%02X%02X%02X'%(int(r*f),int(g*f),int(b*f))
    t=f-1; return '#%02X%02X%02X'%(int(r+(255-r)*t),int(g+(255-g)*t),int(b+(255-b)*t))
FOLD={'folder':'star','user-home':'home','user-desktop':'desktop','folder-documents':'documents','folder-downloads':'downloads','folder-pictures':'pictures','folder-music':'music','folder-videos':'videos'}
def write_theme(dirn,name,comment,inherits,P,with_extra):
    os.makedirs(B+f'icons/{dirn}/scalable/places',exist_ok=True)
    dirs=['scalable/places']
    for fn,gl in FOLD.items():
        open(B+f'icons/{dirn}/scalable/places/{fn}.svg','w').write(folder(P['main'],P['dark'],P['light'],P['band'],P['dia'],P['mark'],gl,gid='g'))
    open(B+f'icons/{dirn}/scalable/places/folder-open.svg','w').write(folder(P['main'],P['dark'],P['light'],P['band'],P['dia'],P['mark'],opened=True,gid='g'))
    if with_extra:
        os.makedirs(B+f'icons/{dirn}/scalable/devices',exist_ok=True); os.makedirs(B+f'icons/{dirn}/scalable/apps',exist_ok=True); os.makedirs(B+f'icons/{dirn}/symbolic/apps',exist_ok=True)
        open(B+f'icons/{dirn}/scalable/places/user-trash.svg','w').write(basket())
        open(B+f'icons/{dirn}/scalable/places/user-trash-full.svg','w').write(basket(True))
        open(B+f'icons/{dirn}/scalable/devices/drive-harddisk.svg','w').write(drive())
        open(B+f'icons/{dirn}/scalable/apps/com.webaugur.Ammonite.svg','w').write(app)
        open(B+f'icons/{dirn}/symbolic/apps/com.webaugur.Ammonite-symbolic.svg','w').write(sym)
        dirs+=['scalable/devices','scalable/apps','symbolic/apps']
    ctx={'places':'Places','devices':'Devices','apps':'Applications'}
    t=f'[Icon Theme]\nName={name}\nComment={comment}\nInherits={inherits}\nExample=folder\nDirectories={",".join(dirs)}\n'
    for d in dirs:
        t+=f'\n[{d}]\nSize={16 if d.startswith("symbolic") else 64}\nMinSize=8\nMaxSize=512\nType=Scalable\nContext={ctx[d.split("/")[1]]}\n'
    open(B+f'icons/{dirn}/index.theme','w').write(t)
write_theme('Ammonite-Cherokee','Ammonite Cherokee','Ammonite spatial desktop icons with Cherokee rivercane double-weave trim and seven-pointed star','Adwaita,hicolor',BASE,True)
VAR={}
for c in CL:
    col=c['color']; cid=c['id']; dn='Ammonite-Cherokee-'+c['name'].replace(' ','')
    if cid=='paint': PP=dict(main='#E4DED2',dark='#B9B1A2',light='#FBF8F2',band='#5F5A53',dia='#F5F0E8',mark='#5F5A53')
    elif cid=='longhair': PP=dict(main=col,dark=shade(col,0.72),light=shade(col,1.35),band=shade(col,0.45),dia='#FBF3D8',mark='#5A4510')
    else: PP=dict(main=col,dark=shade(col,0.7),light=shade(col,1.3),band=shade(col,0.45),dia='#F5F0E8',mark='#FBF8F2')
    VAR[cid]=dn
    write_theme(dn,f'Ammonite Cherokee — {c["name"]} Clan',f'{c["name"]} Clan ({c["syl"]}) folders in the traditional clan color ({c["color_name"]}); {c["short"]}','Ammonite-Cherokee,Adwaita,hicolor',PP,False)
json.dump(VAR,open(B+'src/variants.json','w'))
# ---------- GDM badge ----------
emb_small=emblem_svg(['#B5452B','#EAE2D4','#B5452B','#8E3A22'])
inner=emb_small.split('>',1)[1].rsplit('</svg>',1)[0]
gdm=(f'<svg xmlns="http://www.w3.org/2000/svg" width="512" height="128" viewBox="0 0 512 128">'
     f'<g transform="translate(6,6) scale({116/1024})">{inner}</g>'
     '<text x="140" y="82" font-family="DejaVu Sans" font-weight="bold" font-size="50" letter-spacing="7" fill="#F5F0E8">AMMONITE</text>'
     '<rect x="142" y="96" width="350" height="3" rx="1.5" fill="#C98A2B"/></svg>')
open(B+'branding/ammonite-gdm-logo.svg','w').write(gdm)
png(gdm,512,128).save(B+'branding/ammonite-gdm-logo.png')
# ---------- GRUB ----------
W,H=1920,1080
g=f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><defs><linearGradient id="sky" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#101222"/><stop offset="0.6" stop-color="#1A1C30"/><stop offset="1" stop-color="#141318"/></linearGradient>'
g+='<radialGradient id="vig" cx="0.5" cy="0.45" r="0.75"><stop offset="0.5" stop-color="#000" stop-opacity="0"/><stop offset="1" stop-color="#000" stop-opacity="0.55"/></radialGradient></defs>'
g+=f'<rect width="{W}" height="{H}" fill="url(#sky)"/>'
import random; random.seed(7)
for i in range(90):
    x=random.uniform(120,W-120); y=random.uniform(110,520); r=random.uniform(0.6,1.6)
    g+=f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{r:.1f}" fill="#E8E2F0" fill-opacity="{random.uniform(0.15,0.45):.2f}"/>'
layers=[(720,'#242742',60),(790,'#1E2036',50),(860,'#191A2B',45),(930,'#141420',35)]
for k,(base,colr,amp) in enumerate(layers):
    pts=[]
    for x in range(0,W+20,20):
        y=base-amp*(0.6*math.sin(x/260+k*1.7)+0.3*math.sin(x/97+k)+0.15*math.sin(x/41+k*3))
        pts.append(f'{x},{y:.1f}')
    g+=f'<path d="M0,{H} L'+' L'.join(pts)+f' L{W},{H} Z" fill="{colr}"/>'
    g+=f'<rect x="0" y="{base-30}" width="{W}" height="60" fill="#8890B8" fill-opacity="0.035"/>'
g+=f'<rect width="{W}" height="{H}" fill="url(#vig)"/>'
g+=f'<rect x="56" y="56" width="{W-112}" height="{H-112}" fill="none" stroke="#B07A3A" stroke-opacity="0.5" stroke-width="2"/>'
g+=f'<rect x="72" y="72" width="{W-144}" height="{H-144}" fill="none" stroke="#B07A3A" stroke-opacity="0.25" stroke-width="1"/>'
for i in range(int((W-160)/28)+1):
    x=80+i*28
    for y in (64,H-64):
        g+=diamond(x,y,6,6,0,'none',f'stroke="#B07A3A" stroke-opacity="0.45" stroke-width="1.5"')
for i in range(int((H-200)/28)+1):
    y=100+i*28
    for x in (64,W-64):
        g+=diamond(x,y,6,6,0,'none',f'stroke="#B07A3A" stroke-opacity="0.45" stroke-width="1.5"')
for (x,y) in ((64,64),(W-64,64),(64,H-64),(W-64,H-64)):
    g+=f'<rect x="{x-14}" y="{y-14}" width="28" height="28" fill="#141318"/><path d="{star(x,y,12,5.5)}" fill="#C98A2B" fill-opacity="0.8"/>'
g+='</svg>'
open(B+'branding/ammonite-grub-bg.svg','w').write(g)
png(g,W,H).convert('RGB').save(B+'branding/ammonite-grub-bg.png')
print('icons+branding done')
