# Executed by dmgbuild with paths supplied by package.sh.
format = "UDZO"
filesystem = "HFS+"
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]
background = defines["background"]
window_rect = ((150, 130), (620, 350))
icon_size = 108
text_size = 14
icon_locations = {"Cost Lens.app": (161, 186), "Applications": (459, 186)}
show_status_bar = show_toolbar = show_pathbar = show_sidebar = False
