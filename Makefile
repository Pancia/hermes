BIN = ~/.local/bin/hermes
# A stable signing identity, so macOS keeps Hermes's permissions across rebuilds.
# An ad-hoc signature changes with every build, and macOS then asks again.
SIGN_ID = Dotfiles Local Apps

build:
	swift build -c release

install: build
	cp .build/release/Hermes $(BIN)
	xattr -cr $(BIN)
	@if security find-identity -p codesigning | grep -q '"$(SIGN_ID)"'; then \
		codesign --force -s "$(SIGN_ID)" --identifier org.pancia.hermes $(BIN); \
	else \
		echo "warning: no '$(SIGN_ID)' identity; signing ad-hoc (macOS will ask for permissions again)"; \
		codesign --force -s - --identifier org.pancia.hermes $(BIN); \
	fi

restart:
	@hs -c 'hs.alert.show("Hermes: rebuilding...")'
	@$(MAKE) install
	service restart hermes
	@hs -c 'hs.alert.show("Hermes: back up")'

.PHONY: build install restart
