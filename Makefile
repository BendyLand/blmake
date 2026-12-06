CXX      ?= g++
CXXFLAGS ?= -Wall -Wextra -O2
STD_FLAG := -std=c++20
PREFIX   ?= /usr/local

# Auto-detect installed Lua package via pkg-config (works across Linux & macOS)
LUA_PKG := $(shell for pkg in lua5.4 lua-5.4 lua5.3 lua-5.3 lua lua5.2 luajit; do \
	pkg-config --exists $$pkg 2>/dev/null && { echo $$pkg; break; }; \
done)

ifneq ($(LUA_PKG),)
LUA_CFLAGS := $(shell pkg-config --cflags $(LUA_PKG))
LUA_LIBS   := $(shell pkg-config --libs $(LUA_PKG))
else
LUA_CFLAGS ?=
LUA_LIBS   ?= -llua
endif

TARGET    := blmake
BUILD_DIR := build
SRCS      := src/main.cpp src/utils.cpp src/build.cpp src/os.cpp src/gen.cpp
OBJS      := $(patsubst src/%.cpp,$(BUILD_DIR)/%.o,$(SRCS))
DEPS      := $(OBJS:.o=.d)

.PHONY: all debug clean install

all: $(TARGET)

$(TARGET): $(OBJS)
	$(CXX) $(STD_FLAG) $(CXXFLAGS) $(OBJS) $(LUA_LIBS) -o $@

$(BUILD_DIR)/%.o: src/%.cpp | $(BUILD_DIR)
	$(CXX) $(STD_FLAG) $(CXXFLAGS) $(LUA_CFLAGS) -MMD -MP -c $< -o $@

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

debug: CXXFLAGS := -Wall -Wextra -O0 -g
debug: clean $(TARGET)

install: $(TARGET)
	install -d $(DESTDIR)$(PREFIX)/bin
	install -m 755 $(TARGET) $(DESTDIR)$(PREFIX)/bin/$(TARGET)

clean:
	rm -rf $(BUILD_DIR) $(TARGET)

-include $(DEPS)
