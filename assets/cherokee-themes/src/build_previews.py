
import json, io, os, cairosvg
import xml.etree.ElementTree as ET
from PIL import Image, ImageDraw, ImageFont, ImageEnhance
B='/workspace/ammonite-cherokee-art/'
pal=json.load(open(B+'palette/clans-palette.json')); CL=pal['clans']
VAR=json.load(open(B+'src/variants.json'))
DJ='/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'; DJB='/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'; CH=B+'src/fonts/NotoSansCherokee.ttf'
F=lambda p,s: ImageFont.truetype(p,s)
def rgb(h): h=h.lstrip('#'); return tuple(int(h[i:i+2],16) for i in (0,2,4))
def lum(h):
    def c(v): v/=255; return v/12.92 if v<=0.03928 else ((v+0.055)/1.055)**2.4
    r,g,b=rgb(h); return 0.2126*c(r)+0.7152*c(g)+0.0722*c(b)
# darken longhair-dark for dark mode (from raw, once)
raw=Image.open(B+'wallpapers/raw/longhair-dark-raw.jpg').convert('RGB')
raw=ImageEnhance.Brightness(raw).enhance(0.72)
raw.resize((2560,1440),Image.LANCZOS).save(B+'wallpapers/longhair-dark.jpg','JPEG',quality=88,optimize=True,progressive=True)
# XML
x='<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE wallpapers SYSTEM "gnome-wp-list.dtd">\n<wallpapers>\n'
for c in CL:
    x+=f'''  <wallpaper deleted="false">
    <name>Cherokee {c["name"]} Clan</name>
    <filename>/usr/share/backgrounds/ammonite-cherokee/{c["id"]}-light.jpg</filename>
    <filename-dark>/usr/share/backgrounds/ammonite-cherokee/{c["id"]}-dark.jpg</filename-dark>
    <options>zoom</options>
    <shade_type>solid</shade_type>
    <pcolor>{c["light"]["bg"]}</pcolor>
    <scolor>{c["dark"]["bg"]}</scolor>
  </wallpaper>
'''
x+='</wallpapers>\n'
open(B+'wallpapers/ammonite-cherokee-wallpapers.xml','w').write(x)
t=ET.parse(B+'wallpapers/ammonite-cherokee-wallpapers.xml'); print('xml ok',len(t.getroot()))
# wallpaper preview v2
W,H=640,360
sheet=Image.new('RGB',(2*W+30,7*(H+36)+10),(30,28,32)); d=ImageDraw.Draw(sheet)
for i,c in enumerate(CL):
    for j,mo in enumerate(['light','dark']):
        im=Image.open(B+f'wallpapers/{c["id"]}-{mo}.jpg'); assert im.size==(2560,1440)
        xx=10+j*(W+10); yy=10+i*(H+36)
        d.text((xx,yy),f'{c["name"].upper()} CLAN  ·  {c["color_name"]}  ·  {mo}',fill=(240,235,225),font=F(DJB,20))
        sheet.paste(im.resize((W,H),Image.LANCZOS),(xx,yy+28))
sheet.save(B+'preview_wallpapers_clans_v2.png')
# swatch poster
PW=2600; RH=250; top=150
im=Image.new('RGB',(PW,top+RH*7+40),(28,26,30)); d=ImageDraw.Draw(im)
d.text((40,40),'Ammonite Cherokee — Seven Clans palette',fill=(245,240,232),font=F(DJB,48))
d.text((40,102),'Clan colors: Wolf red · Paint white · Deer brown · Bird purple · Long Hair yellow · Blue blue · Wild Potato green   (roles: Cherokee Nation)',fill=(168,159,146),font=F(DJ,22))
keys=['bg','surface','fg','muted','accent','accent_fg','secondary','border']
for i,c in enumerate(CL):
    y=top+i*RH
    d.rectangle((30,y+10,PW-30,y+RH-10),fill=(36,34,38))
    d.rounded_rectangle((50,y+30,230,y+210),18,fill=rgb(c['color']),outline=(90,85,95),width=2)
    tc=(22,21,23) if lum(c['color'])>0.35 else (245,240,232)
    d.text((140,y+185),c['color'],fill=tc,font=F(DJB,20),anchor='mm')
    d.text((255,y+30),f'{c["name"]} Clan',fill=(245,240,232),font=F(DJB,38))
    d.text((255,y+80),c['syl'],fill=(240,200,120),font=F(CH,40))
    d.text((255+40*len(c['syl'])+40,y+86),f'{c["latin"]}  ·  {c["color_name"]}  ·  {c["wood"]}',fill=(200,192,180),font=F(DJ,24))
    d.text((255,y+140),c['short'],fill=(225,218,205),font=F(DJB,24))
    role=c['role']; role=role if len(role)<70 else role[:67].rsplit(' ',1)[0]+'…'
    d.text((255,y+176),role,fill=(168,159,146),font=F(DJ,19))
    for m,(mode,x0) in enumerate((('light',1050),('dark',1820))):
        p=c[mode]
        d.text((x0,y+22),mode.upper(),fill=(200,192,180),font=F(DJB,20))
        for k,key in enumerate(keys):
            xx=x0+k*92; 
            d.rectangle((xx,y+55,xx+84,y+150),fill=rgb(p[key]),outline=(80,76,84))
            d.text((xx+42,y+165),key.replace('accent_fg','acc_fg').replace('secondary','second'),fill=(168,159,146),font=F(DJ,14),anchor='mm')
            d.text((xx+42,y+188),p[key],fill=(225,218,205),font=F(DJ,15),anchor='mm')
        # sample button
        d.rounded_rectangle((x0,y+202,x0+180,y+232),8,fill=rgb(p['accent']))
        d.text((x0+90,y+217),'Button',fill=rgb(p['accent_fg']),font=F(DJB,16),anchor='mm')
        d.rectangle((x0+200,y+202,x0+730,y+232),fill=rgb(p['bg']))
        d.text((x0+210,y+217),'Window text',fill=rgb(p['fg']),font=F(DJ,16),anchor='lm')
        d.text((x0+340,y+217),'muted',fill=rgb(p['muted']),font=F(DJ,16),anchor='lm')
        d.text((x0+420,y+217),'link/accent',fill=rgb(p['accent_text']),font=F(DJB,16),anchor='lm')
        for a_i,a in enumerate(p['ansi'][:8]): d.rectangle((x0+540+a_i*23,y+206,x0+560+a_i*23,y+228),fill=rgb(a))
im.save(B+'palette/palette_swatch.png')
# icons & branding preview
def svgpng(path,w,h=None,recolor=None):
    s=open(path).read()
    if recolor: s=s.replace('#241f31',recolor)
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=s.encode(),output_width=w,output_height=h or w))).convert('RGBA')
PW=2700; PH=1900
pv=Image.new('RGBA',(PW,PH),(0,0,0,255))
for half,(bg,fg,sym) in enumerate((('#F5F0E8',(34,31,34),'#241f31'),('#161517',(237,230,218),'#EDE6DA'))):
    y0=half*(PH//2); panel=Image.new('RGBA',(PW,PH//2),rgb(bg)+(255,)); d=ImageDraw.Draw(panel)
    d.text((30,20),('LIGHT' if half==0 else 'DARK')+' surface',fill=fg,font=F(DJB,26))
    app=Image.open(B+'icons/com.webaugur.Ammonite.png'); panel.alpha_composite(app.resize((240,240),Image.LANCZOS),(30,70))
    xx=290
    for n in (128,64,48,32,24,16):
        a=Image.open(B+f'icons/hicolor/{n}x{n}/apps/com.webaugur.Ammonite.png'); panel.alpha_composite(a,(xx,70+(128-n)))
        xx+=n+20
    d.text((290,210),'app icon 1024→16',fill=fg,font=F(DJ,18))
    xx=780
    for n in (64,32,16):
        panel.alpha_composite(svgpng(B+'icons/com.webaugur.Ammonite-symbolic.svg',n,recolor=sym),(xx,70+(64-n))); xx+=n+20
    d.text((780,150),'symbolic',fill=fg,font=F(DJ,18))
    osl=Image.open(B+'branding/ammonite-os-logo-256.png'); panel.alpha_composite(osl.resize((200,200),Image.LANCZOS),(980,60))
    d.text((980,262),'OS logo',fill=fg,font=F(DJ,18))
    if half==1:
        panel.alpha_composite(Image.open(B+'branding/ammonite-gdm-logo.png'),(1210,90)); d.text((1210,262),'GDM badge',fill=fg,font=F(DJ,18))
        panel.paste(Image.open(B+'branding/ammonite-grub-bg.png').resize((768,432),Image.LANCZOS),(1880,30))
        dd=ImageDraw.Draw(panel); 
        for k,tx in enumerate(['*Ammonite Linux','Advanced options for Ammonite Linux','UEFI Firmware Settings']): dd.text((2264,170+k*30),tx,fill=(255,255,255),font=F(DJ,18),anchor='mm')
        dd.text((1880,468),'GRUB background (sample menu text overlaid in preview only)',fill=fg,font=F(DJ,16))
    else:
        g=Image.open(B+'branding/ammonite-gdm-logo.png'); dk=Image.new('RGBA',(540,150),(22,21,23,255)); dk.alpha_composite(g,(14,11)); panel.alpha_composite(dk,(1210,80)); d.text((1210,262),'GDM badge (on GDM dark)',fill=fg,font=F(DJ,18))
    names=['folder','folder-open','user-home','user-desktop','folder-documents','folder-downloads','folder-pictures','folder-music','folder-videos','user-trash','user-trash-full','drive-harddisk']
    xx=30; yb=300
    d.text((30,yb),'Ammonite-Cherokee base theme',fill=fg,font=F(DJB,18))
    for nm in names:
        sub='devices' if nm=='drive-harddisk' else 'places'
        panel.alpha_composite(svgpng(B+f'icons/Ammonite-Cherokee/scalable/{sub}/{nm}.svg',96),(xx,yb+28)); xx+=108
    panel.alpha_composite(svgpng(B+'icons/Ammonite-Cherokee/scalable/places/folder.svg',48),(xx+10,yb+76)); panel.alpha_composite(svgpng(B+'icons/Ammonite-Cherokee/scalable/places/folder.svg',24),(xx+70,yb+100)); panel.alpha_composite(svgpng(B+'icons/Ammonite-Cherokee/scalable/places/folder.svg',16),(xx+104,yb+108))
    yc=yb+150
    vnames=['folder','folder-open','user-home','user-desktop','folder-documents','folder-downloads','folder-pictures','folder-music','folder-videos']
    for i,c in enumerate(CL):
        col=i%4; row=i//4
        bx=30+col*665; by=yc+row*250
        d.text((bx,by),f'{c["name"]} Clan',fill=fg,font=F(DJB,18))
        for k,nm in enumerate(vnames):
            panel.alpha_composite(svgpng(B+f'icons/{VAR[c["id"]]}/scalable/places/{nm}.svg',64),(bx+(k%5)*128,by+26+(k//5)*104))
    pv.alpha_composite(panel,(0,y0))
pv.convert('RGB').save(B+'preview_icons_and_branding.png')
print('previews done')
