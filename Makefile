CC = xcrun clang
FLAGS = -mmacosx-version-min=13.0 -O2 -Wall -Wextra -Werror -fobjc-arc -ISources/MN1/include -Isrc -Iapp
BUILD = build
APP = $(BUILD)/ELF-MN1.app
CONTENTS = $(APP)/Contents
LIB = $(BUILD)/libMN1.dylib
VIEWER = $(CONTENTS)/MacOS/MN1Viewer

.PHONY: all check verify
all: $(CONTENTS)/_CodeSignature/CodeResources $(BUILD)/mn1

SDK_SRC = Sources/MN1/serial.c Sources/MN1/sensor.c Sources/MN1/optics.c Sources/MN1/descriptor.m Sources/MN1/display.m \
          Sources/MN1/adaptive.c Sources/MN1/lens.c Sources/MN1/stream.c
SDK_HEADERS = Sources/MN1/include/MN1.h Sources/MN1/include/MN1Optics.h

$(LIB): $(SDK_SRC) $(SDK_HEADERS) Makefile
	@mkdir -p $(BUILD)
	$(CC) $(FLAGS) -std=c11 -dynamiclib $(SDK_SRC) \
	    -framework AppKit -framework CoreGraphics -framework CoreFoundation -framework IOKit \
	    -install_name @rpath/libMN1.dylib -o $@

$(BUILD)/mn1: src/cli.m src/probe.m src/probe.h Sources/MN1/include/MN1.h $(LIB)
	$(CC) $(FLAGS) src/cli.m src/probe.m -framework Foundation -L$(BUILD) -lMN1 \
	    -Wl,-rpath,@executable_path -o $@

$(VIEWER): app/main.m app/IndependentOutput.m app/Renderer.m app/Renderer.h app/Tracking.m app/Tracking.h app/Frame.h src/probe.m src/probe.h Sources/MN1/include/MN1.h $(LIB)
	@mkdir -p $(CONTENTS)/MacOS
	$(CC) $(FLAGS) app/main.m app/IndependentOutput.m app/Renderer.m app/Tracking.m src/probe.m -L$(BUILD) -lMN1 \
	    -Wl,-rpath,@executable_path/../Frameworks -framework AppKit -framework MetalKit -framework Metal \
	    -framework UniformTypeIdentifiers -framework QuartzCore -framework CoreGraphics -o $@

$(CONTENTS)/_CodeSignature/CodeResources: $(VIEWER) app/Info.plist app/Scene.metal app/Frame.h Sources/MN1/include/MN1Optics.h $(LIB)
	@mkdir -p $(CONTENTS)/Resources $(CONTENTS)/Frameworks
	cp app/Info.plist $(CONTENTS)/Info.plist
	cat Sources/MN1/include/MN1Optics.h app/Frame.h app/Scene.metal > $(CONTENTS)/Resources/Scene.metal
	cp $(LIB) $(CONTENTS)/Frameworks/
	codesign --force --sign - $(CONTENTS)/Frameworks/libMN1.dylib
	codesign --force --sign - $(APP)

verify: all
	$(VIEWER) --verify

$(BUILD)/panel-check: tests/panel.m Sources/MN1/include/MN1.h app/Frame.h $(LIB)
	@mkdir -p $(BUILD)
	$(CC) $(FLAGS) $< -L$(BUILD) -lMN1 -Wl,-rpath,@executable_path -framework Foundation -framework Metal -o $@

$(BUILD)/sensor-check: tests/sensor.c Sources/MN1/include/MN1.h $(LIB)
	$(CC) $(FLAGS) -std=c11 $< -L$(BUILD) -lMN1 -Wl,-rpath,@executable_path -o $@

$(BUILD)/tracking-check: tests/tracking.m app/Tracking.m app/Tracking.h Sources/MN1/sensor.c Sources/MN1/adaptive.c Sources/MN1/stream.c $(SDK_HEADERS)
	@mkdir -p $(BUILD)
	$(CC) $(FLAGS) tests/tracking.m app/Tracking.m Sources/MN1/sensor.c Sources/MN1/adaptive.c Sources/MN1/stream.c -framework Foundation -framework QuartzCore -o $@

$(BUILD)/adaptive-check: tests/adaptive.c $(LIB)
	$(CC) $(FLAGS) -std=c11 $< -L$(BUILD) -lMN1 -Wl,-rpath,@executable_path -o $@

check: $(BUILD)/panel-check $(BUILD)/adaptive-check $(BUILD)/sensor-check $(BUILD)/tracking-check $(CONTENTS)/_CodeSignature/CodeResources
	$(BUILD)/sensor-check
	$(BUILD)/adaptive-check
	$(BUILD)/tracking-check
	$< $(CONTENTS)/Resources/Scene.metal

.PHONY: sdk package
sdk: $(LIB) $(BUILD)/mn1

# Assemble from an allowlist. Hardware captures and build dependencies stay local.
package: all
	@set -e; root="$$(mktemp -d "$(BUILD)/release.XXXXXX")"; \
	trap 'rm -rf "$$root"' EXIT; \
	out="$$root/ELF-MN1-macOS"; mkdir -p "$$out/lib" "$$out/include"; \
	cp -p $(LIB) $(BUILD)/mn1 "$$out/lib/"; \
	cp Sources/MN1/include/* "$$out/include/"; \
	cp README.md LICENSE Package.swift Makefile "$$out/"; \
	for file in Sources/MN1/*.[cm] Sources/MN1/include/* src/*.[mh] app/*.[mh] app/Scene.metal app/Info.plist \
	    tests/*.[cm] tests/Swift/*.swift examples/*.c examples/HeadPose/*.swift swift/*.swift docs/Integration.md; do \
	    mkdir -p "$$out/$$(dirname "$$file")"; cp "$$file" "$$out/$$file"; \
	done; \
	ditto --norsrc --noextattr "$(APP)" "$$out/ELF-MN1.app"; \
	codesign --verify --deep --strict "$$out/ELF-MN1.app"; \
	ditto -c -k --norsrc --noextattr --keepParent "$$out" "$$root/sdk.zip"; \
	mv "$$root/sdk.zip" $(BUILD)/ELF-MN1-SDK-macOS-arm64.zip
