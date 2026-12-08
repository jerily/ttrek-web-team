PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
PACKAGE_DIR = $(DESTDIR)$(PREFIX)/lib/ttrek-web-team0.2.0

.PHONY: install
install:
	install -d "$(PACKAGE_DIR)"
	cp -R assets i18n pkgIndex.tcl app.json docs defaults README.md team.tcl invitation.tcl library sql schemas templates "$(PACKAGE_DIR)/"
