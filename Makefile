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

# hs waits for its stdin to close, which never happens in some callers (Claude's
# Bash tool), so give it /dev/null. "-": a failed alert must not stop the install.
restart:
	-@timeout 15 hs -c 'hs.alert.show("Hermes: rebuilding...")' </dev/null
	@$(MAKE) install
	service restart hermes
	-@timeout 15 hs -c 'hs.alert.show("Hermes: back up")' </dev/null

# Show every app icon in the real grid; fail if memory goes over the limit.
# Run by hand after a change to views, images or caches. Not part of install.
check-memory: build
	@.build/release/Hermes --check-memory

.PHONY: build install restart check-memory
