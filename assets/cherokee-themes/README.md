# Ammonite Cherokee: Seven Clans artwork

Source data: palette/clans-palette.json (includes source_note)
- wallpapers/: 14 JPGs (<clan>-light/-dark, 2560x1440) and ammonite-cherokee-wallpapers.xml. Install the JPGs to /usr/share/backgrounds/ammonite-cherokee/ and the XML to /usr/share/gnome-background-properties/.
- palette/gtk/*.css: copy one to ~/.config/gtk-4.0/gtk.css (libadwaita).
- palette/terminal/*.ini: load with `dconf load`; the header of each file gives the command.
- icons/Ammonite-Cherokee (base) plus 7 Ammonite-Cherokee-<Clan> variants go in /usr/share/icons/ or ~/.local/share/icons/. The hicolor/ PNG and SVG app icons go in /usr/share/icons/hicolor/.
- branding/: OS logo, GDM badge and GRUB background. The SVG sources are included.
- src/: build scripts (build_palette.py, build_icons.py, build_previews.py) and the raw wallpaper map.
