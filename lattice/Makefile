# Ultimate II+L (LFE5U-25F-6BG256C) builds. Everything runs in the container;
# only programming, which needs USB, happens on the host (see README.md).
IMAGE  := u2pl-tools
DOCKER := docker run --rm -u $(shell id -u):$(shell id -g) -v $(CURDIR):/work $(IMAGE)

.PHONY: image probe clean

probe: image
	$(DOCKER) make -f probe/build.mk

image:
	docker build -q -t $(IMAGE) .

clean:
	rm -rf build
