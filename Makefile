revision = 13d3c78010cf0d6e04cbfd5875cf55c2eaa2d5c7

m1ddc:
	git init -q .ddc
	git -C .ddc fetch --depth=1 https://github.com/waydabber/m1ddc $(revision)
	git -C .ddc checkout --detach $(revision)
	MACOSX_DEPLOYMENT_TARGET=13.0 $(MAKE) -C .ddc -B binary
	cp .ddc/m1ddc .

.PHONY: test
test:
	/bin/zsh -f test.zsh

.PHONY: test-network
test-network: build/test-network
	build/test-network

build/test-network: Link.swift tests/Network.swift
	mkdir -p build
	swiftc Link.swift tests/Network.swift -o build/test-network

bundle = build/Dell KVM.app/Contents
.PHONY: app
app: m1ddc
	mkdir -p "$(bundle)/MacOS" "$(bundle)/Resources"
	swiftc -target arm64-apple-macosx13.0 -O main.swift Panel.swift Link.swift Sharing.swift -o "$(bundle)/MacOS/DellKVM"
	cp Info.plist "$(bundle)/"
	cp kvm m1ddc .ddc/LICENSE "$(bundle)/Resources/"
	codesign --force --sign - "$(bundle)/Resources/m1ddc"
	codesign --force --sign - "build/Dell KVM.app"
