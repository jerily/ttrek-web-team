PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
PACKAGE_DIR = $(DESTDIR)$(PREFIX)/lib/ttrek-web-team0.3.5

.PHONY: install test
install:
	install -d "$(PACKAGE_DIR)"
	cp -R assets i18n pkgIndex.tcl LICENSE app.json docs README.md team.tcl invitation.tcl groups.tcl library sql api templates "$(PACKAGE_DIR)/"

test:
	$(TCLSH) tests/groups.test
