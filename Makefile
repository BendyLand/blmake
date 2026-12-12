PREFIX   ?= /usr/local
RELEASE  := bin/release/blmake
BOOT_MAK := build/bootstrap/Makefile

.PHONY: all bootstrap embed test install clean

all:
	@if [ -f "$(BOOT_MAK)" ] && [ -x "build/bootstrap/premake_bootstrap" ]; then \
		./build/bootstrap/premake_bootstrap --file=cmake-bns.lua embed && \
		$(MAKE) -C build/bootstrap config=release; \
	else \
		./Bootstrap.sh; \
	fi
	@ln -sf $(RELEASE) ./blmake

bootstrap:
	./Bootstrap.sh
	@ln -sf $(RELEASE) ./blmake

embed:
	@if [ -x "$(RELEASE)" ]; then \
		./$(RELEASE) --file=cmake-bns.lua --scripts=. embed; \
	elif [ -x "build/bootstrap/premake_bootstrap" ]; then \
		./build/bootstrap/premake_bootstrap --file=cmake-bns.lua embed; \
	else \
		./Bootstrap.sh; \
	fi

test: all
	./$(RELEASE) --file=cmake-bns.lua --scripts=. test

install: all
	install -d $(DESTDIR)$(PREFIX)/bin
	install -m 755 $(RELEASE) $(DESTDIR)$(PREFIX)/bin/blmake
	ln -sf blmake $(DESTDIR)$(PREFIX)/bin/cmake-bns

clean:
	rm -rf bin build obj ./blmake
