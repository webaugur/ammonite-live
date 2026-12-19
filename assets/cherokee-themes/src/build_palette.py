
import json, colorsys, uuid, os
from PIL import Image, ImageDraw, ImageFont
B='/workspace/ammonite-cherokee-art/'
def h2r(h): h=h.lstrip('#'); return tuple(int(h[i:i+2],16)/255 for i in (0,2,4))
def r2h(r): return '#%02X%02X%02X'%tuple(max(0,min(255,round(x*255))) for x in r)
def lum(h):
    def c(v): return v/12.92 if v<=0.03928 else ((v+0.055)/1.055)**2.4
    r,g,b=h2r(h); return 0.2126*c(r)+0.7152*c(g)+0.0722*c(b)
def cr(a,b):
    la,lb=sorted([lum(a),lum(b)],reverse=True); return (la+0.05)/(lb+0.05)
def setl(h,l):
    r,g,b=h2r(h); hh,ll,ss=colorsys.rgb_to_hls(r,g,b); return r2h(colorsys.hls_to_rgb(hh,l,ss))
def fit(h,against,target=4.6,darker=True):
    r,g,b=h2r(h); hh,ll,ss=colorsys.rgb_to_hls(r,g,b)
    l=ll
    for _ in range(200):
        c=r2h(colorsys.hls_to_rgb(hh,l,ss))
        if cr(c,against)>=target: return c
        l = l-0.005 if darker else l+0.005
        l=max(0,min(1,l))
    return c
clans=[
 dict(id='wolf',name='Wolf',latin='Aniwaya',syl='ᎠᏂᏩᏯ',color_name='Red',color='#B22A2A',wood='Hickory',
  role='Protectors of the people and the largest clan; in the Peace Chief / War Chief government the War Chief came from this clan.',short='Protectors · War Chiefs'),
 dict(id='paint',name='Paint',latin='Aniwodi',syl='ᎠᏂᏬᏗ',color_name='White',color='#EEEAE1',wood='Locust',
  role='Prominent medicine people (healers and wise men); medicine is often "painted" on a patient after harvesting and mixing it. Also called the Red Paint Clan.',short='Medicine people · Healers'),
 dict(id='deer',name='Deer',latin='Aniawi',syl='ᎠᏂᎠᏫ',color_name='Brown',color='#7B4F2C',wood='Oak',
  role='Fast runners and hunters who respected and cared for the animals; earthly messengers carrying word from village to village; keepers of the deer.',short='Runners · Hunters · Messengers'),
 dict(id='bird',name='Bird',latin='Anitsiskwa',syl='ᎠᏂᏥᏍᏆ',color_name='Purple',color='#6A3E9E',wood='Maple',
  role='Messengers between earth and Heaven (the People and the Creator); responsible for caring for the birds and the only clan able to collect eagle feathers. Subdivisions: Raven, Turtle Dove, Eagle.',short='Spiritual messengers · Keepers of birds'),
 dict(id='longhair',name='Long Hair',latin='Anigilohi',syl='ᎠᏂᎩᎶᎯ',color_name='Yellow',color='#E2B227',wood='Beech',
  role='A very peaceful clan; the Peace Chief came from this clan, and strangers, orphans and prisoners of war were adopted into it. Subdivisions: Twister, Wind, Strangers.',short='Peace Chiefs · Peacemakers'),
 dict(id='blue',name='Blue',latin='Anisahoni',syl='ᎠᏂᏌᎰᏂ',color_name='Blue',color='#2E5EAA',wood='Ash',
  role='Known for making special medicines for the children (associated with the blue holly). Subdivisions: Panther or Wildcat, and Bear (considered the oldest clan).',short='Medicine for children'),
 dict(id='wildpotato',name='Wild Potato',latin='Anigatogewi',syl='ᎠᏂᎦᏙᎨᏫ',color_name='Green',color='#3E7F3A',wood='Birch',
  role='Keepers of the land and gatherers; the wild potato was a main staple of Cherokee life back east. Subdivision: Blind Savannah.',short='Keepers of the land · Gatherers'),
]
L=dict(bg='#F5F0E8',surface='#FBF8F2',surface2='#EAE2D4',fg='#221F22',muted='#5C564E',border='#D6CCBB')
D=dict(bg='#161517',surface='#222024',surface2='#2C292E',fg='#EDE6DA',muted='#A89F92',border='#3A363C')
ANSI_D=['#222024','#E06C6C','#8CC47A','#E2B84F','#6E9BE0','#B48AD8','#5FB8B0','#D9D0C2','#5A5560','#F08A8A','#A8DB96','#F2CF6E','#93B6F0','#CBA6EC','#82D2CA','#F5F0E8']
ANSI_L=['#2A2729','#A62B2B','#2F6B2A','#8A5A00','#2A55A0','#6A3E9E','#1F6E6A','#D6CCBB','#5C564E','#C23B3B','#3D8436','#A66E00','#3A67B8','#8150B8','#2A8781','#F5F0E8']
for c in clans:
    t=c['color']
    if c['id']=='paint':
        la='#5F5A53'; lafg='#F5F0E8'   # white cannot be an accent on ivory; use kaolin-stone grey with white text
        da='#EEEAE1'; dafg='#161517'
    else:
        if lum(t)>0.4:  # yellow: dark text on accent
            la=fit(t,'#F5F0E8',3.0,True); lafg='#221F22'
            if cr(la,lafg)<4.5: la=fit(la,'#221F22',4.6,False)
        else:
            la=fit(t,'#FFFFFF',4.6,True); lafg='#FFFFFF'
        da=fit(t,'#161517',5.5,False); dafg='#161517'
    lat=fit(la if c['id']!='longhair' else t,'#F5F0E8',4.6,True)  # accent as text on bg
    dat=fit(da,'#161517',5.5,False)
    sec_l=fit('#B5652B','#F5F0E8',4.6,True); sec_d=fit('#D9955A','#161517',5.5,False)
    al=list(ANSI_L); ad=list(ANSI_D)
    c['light']=dict(bg=L['bg'],surface=L['surface'],surface_alt=L['surface2'],fg=L['fg'],muted=L['muted'],accent=la,accent_fg=lafg,accent_text=lat,
        secondary=sec_l,border=L['border'],success='#2F6B2A',warning='#8A5A00',error='#A62B2B',ansi=al)
    c['dark']=dict(bg=D['bg'],surface=D['surface'],surface_alt=D['surface2'],fg=D['fg'],muted=D['muted'],accent=da,accent_fg=dafg,accent_text=dat,
        secondary=sec_d,border=D['border'],success='#8CC47A',warning='#E2B84F',error='#E06C6C',ansi=ad)
    c['contrast']=dict(light_fg_on_bg=round(cr(L['fg'],L['bg']),2),light_muted_on_bg=round(cr(L['muted'],L['bg']),2),light_accent_fg_on_accent=round(cr(lafg,la),2),light_accent_text_on_bg=round(cr(lat,L['bg']),2),
        dark_fg_on_bg=round(cr(D['fg'],D['bg']),2),dark_muted_on_bg=round(cr(D['muted'],D['bg']),2),dark_accent_fg_on_accent=round(cr(dafg,da),2),dark_accent_text_on_bg=round(cr(dat,D['bg']),2))
doc=dict(name='Ammonite Cherokee Seven Clans',
 source_note='Clan names, Cherokee syllabary and roles: Cherokee Nation, "Cherokee Clans" (cherokee.org, archived 2018-03-30 https://web.archive.org/web/20180330145845/http:/www.cherokee.org/About-The-Nation/Culture/General/Cherokee-Clans) and Wikipedia "Cherokee clans" for syllabary. Clan colors and woods: the widely used traditional set (Wolf red, Paint white, Deer brown, Bird purple, Long Hair yellow, Blue blue, Wild Potato green) from aaanativearts.com/cherokee/cherokee-clans.htm, matching several other community sources. The Cherokee Nation page itself does not list colors, and color attributions differ in some community sources; this set is used consistently throughout. Hex values are design interpretations of the named colors, not official codes.',
 neutrals=dict(light=L,dark=D),clans=clans)
os.makedirs(B+'palette/gtk',exist_ok=True); os.makedirs(B+'palette/terminal',exist_ok=True)
json.dump(doc,open(B+'palette/clans-palette.json','w'),ensure_ascii=False,indent=2)
for c in clans:
  for mode in ('light','dark'):
    p=c[mode]; dark=mode=='dark'
    hb = p['surface_alt'] if not dark else '#1D1B1F'
    side = p['surface_alt'] if not dark else '#1B1A1D'
    css=f"""/* Ammonite Cherokee — {c['name']} Clan ({c['syl']} {c['latin']}) — {mode} mode
 * Traditional clan color: {c['color_name']}. Role: {c['short']}.
 * Install: copy to ~/.config/gtk-4.0/gtk.css (libadwaita apps) — see README. */
@define-color accent_color {p['accent_text']};
@define-color accent_bg_color {p['accent']};
@define-color accent_fg_color {p['accent_fg']};
@define-color destructive_color {p['error']};
@define-color destructive_bg_color {p['error']};
@define-color destructive_fg_color {'#161517' if dark else '#FFFFFF'};
@define-color success_color {p['success']};
@define-color success_bg_color {p['success']};
@define-color success_fg_color {'#161517' if dark else '#FFFFFF'};
@define-color warning_color {p['warning']};
@define-color warning_bg_color {p['warning']};
@define-color warning_fg_color {'#161517' if dark else '#FFFFFF'};
@define-color error_color {p['error']};
@define-color error_bg_color {p['error']};
@define-color error_fg_color {'#161517' if dark else '#FFFFFF'};
@define-color window_bg_color {p['bg']};
@define-color window_fg_color {p['fg']};
@define-color view_bg_color {p['surface']};
@define-color view_fg_color {p['fg']};
@define-color headerbar_bg_color {hb};
@define-color headerbar_fg_color {p['fg']};
@define-color headerbar_border_color {p['border']};
@define-color headerbar_backdrop_color {p['bg']};
@define-color headerbar_shade_color rgba(0,0,0,{0.36 if dark else 0.07});
@define-color sidebar_bg_color {side};
@define-color sidebar_fg_color {p['fg']};
@define-color sidebar_backdrop_color {p['bg']};
@define-color sidebar_border_color {p['border']};
@define-color card_bg_color {p['surface']};
@define-color card_fg_color {p['fg']};
@define-color card_shade_color rgba(0,0,0,{0.36 if dark else 0.07});
@define-color dialog_bg_color {p['surface']};
@define-color dialog_fg_color {p['fg']};
@define-color popover_bg_color {p['surface']};
@define-color popover_fg_color {p['fg']};
@define-color thumbnail_bg_color {p['surface']};
@define-color thumbnail_fg_color {p['fg']};
@define-color shade_color rgba(0,0,0,{0.36 if dark else 0.07});
@define-color scrollbar_outline_color {'rgba(0,0,0,0.5)' if dark else 'white'};
"""
    open(B+f"palette/gtk/{c['id']}-{mode}.css",'w').write(css)
    u=uuid.uuid5(uuid.NAMESPACE_URL,f"ammonite-cherokee-{c['id']}-{mode}")
    pal=', '.join("'%s'"%x for x in p['ansi'])
    ini=f"""# Ammonite Cherokee — {c['name']} Clan ({c['syl']}) — {mode} GNOME Terminal profile
# Load:  dconf load /org/gnome/terminal/legacy/profiles:/:{u}/ < {c['id']}-{mode}.ini
# then add '{u}' to the list at /org/gnome/terminal/legacy/profiles:/list
[/]
visible-name='Cherokee {c['name']} {mode.title()}'
use-theme-colors=false
background-color='{p['bg']}'
foreground-color='{p['fg']}'
bold-color-same-as-fg=true
cursor-colors-set=true
cursor-background-color='{p['accent']}'
cursor-foreground-color='{p['accent_fg']}'
highlight-colors-set=true
highlight-background-color='{p['accent']}'
highlight-foreground-color='{p['accent_fg']}'
palette=[{pal}]
"""
    open(B+f"palette/terminal/{c['id']}-{mode}.ini",'w').write(ini)
for c in clans: print(c['id'],c['color'],'L',c['light']['accent'],c['light']['accent_text'],'D',c['dark']['accent'],c['contrast'])
