# dmgbuild 설정 — 열면 왼쪽에 앱, 오른쪽에 Applications, 가운데 화살표
# build.sh 가 -D app=<앱 경로> -D bg=<배경 tiff> 로 넘겨 줌
import os
app = defines['app']
files = [app]
symlinks = {'Applications': '/Applications'}
format = 'UDZO'
filesystem = 'HFS+'
default_view = 'icon-view'
background = defines['bg']      # resources/dmg-background.tiff (tools/make_dmg_bg.sh 로 만듦)
window_rect = ((200, 120), (640, 360))
icon_size = 128
text_size = 13
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_locations = {
    os.path.basename(app): (160, 170),
    'Applications': (480, 170),
}
