revision = 13d3c78010cf0d6e04cbfd5875cf55c2eaa2d5c7

m1ddc:
	git init -q .ddc
	git -C .ddc fetch --depth=1 https://github.com/waydabber/m1ddc $(revision)
	git -C .ddc checkout --detach $(revision)
	$(MAKE) -C .ddc binary
	cp .ddc/m1ddc .

.PHONY: test
test:
	/bin/zsh -f test.zsh
