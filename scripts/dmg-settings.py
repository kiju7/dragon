# dmgbuild 설정 (scripts/make-dmg.sh 가 씀). 값은 -D 로 받음: app=<DragOn.app 경로>, root=<저장소>
# 창 640×400, 밝은 배경(assets/dmg-background.png, @2x 자동 사용), 앱 → Applications 끌어다 놓기
import os

app = defines["app"]
root = defines["root"]

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extension = ["DragOn.app"]

background = os.path.join(root, "assets", "dmg-background.png")
window_rect = ((200, 120), (640, 400))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 112
text_size = 13
# 아이콘 가운데 자리 (창 왼쪽 위 기준). 배경 그림의 화살표와 맞춤
icon_locations = {"DragOn.app": (180, 160), "Applications": (460, 160)}
