# Short names for the scripts. None of these starts Glide or changes a setting.
.PHONY: help check pictures menu inspect version release
PY = /usr/bin/python3 -I

help:
	@echo "make check               run all offline checks"
	@echo "make pictures            draw the interface into pictures"
	@echo "make menu                click through the menu bar panel (hands off for half a minute)"
	@echo "make inspect             build without releasing, and list what the app uses"
	@echo "make version V=1.7.0     set the next version everywhere"
	@echo "make release             build and sign the app into Releases"

check:
	@$(PY) Scripts/check.py

pictures:
	@$(PY) Scripts/render_views.py

menu:
	@$(PY) Scripts/render_views.py --menu

inspect:
	@$(PY) Scripts/build_app.py --inspect

version:
	@$(PY) Scripts/version.py "$(V)"

release:
	@$(PY) Scripts/build_app.py --release
