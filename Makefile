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
	@if [ -n "$$SUDO_UID" ] && [ -n "$$SUDO_GID" ]; then \
		chown -R "$$SUDO_UID:$$SUDO_GID" bin build src/scripts.c ./blmake 2>/dev/null || true; \
	fi

bootstrap:
	./Bootstrap.sh
	@ln -sf $(RELEASE) ./blmake
	@if [ -n "$$SUDO_UID" ] && [ -n "$$SUDO_GID" ]; then \
		chown -R "$$SUDO_UID:$$SUDO_GID" bin build src/scripts.c ./blmake 2>/dev/null || true; \
	fi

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

install:
	@if [ ! -x "$(RELEASE)" ]; then \
		$(MAKE) all; \
	fi
	install -d $(DESTDIR)$(PREFIX)/bin
	install -m 755 $(RELEASE) $(DESTDIR)$(PREFIX)/bin/blmake
	ln -sf blmake $(DESTDIR)$(PREFIX)/bin/cmake-bns

clean:
	rm -rf bin build obj ./blmake cmake-bns.make
	rm -f contrib/lua/Makefile contrib/luashim/Makefile contrib/zlib/Makefile contrib/libzip/Makefile contrib/curl/Makefile binmodules/example/Makefile binmodules/luasocket/Makefile
	rm -rf contrib/*/obj contrib/*/bin binmodules/*/obj
