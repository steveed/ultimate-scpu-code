# Ultimate II+L (LFE5U-25F-6BG256C) builds. Everything runs in the container;
# only programming, which needs USB, happens on the host (see README.md).
IMAGE  := u2pl-tools
DOCKER := docker run --rm -u $(shell id -u):$(shell id -g) -v $(CURDIR):/work $(IMAGE)

.PHONY: image probe memtest memtest-sim listen listen-sim clean

probe: image
	$(DOCKER) make -f probe/build.mk

memtest: image
	$(DOCKER) make -j4 -f memtest/build.mk

memtest-sim: image
	$(DOCKER) make -j4 -f memtest/build.mk sim

listen: image
	$(DOCKER) make -f listen/build.mk

listen-sim: image
	$(DOCKER) make -f listen/build.mk sim

image:
	docker build -q -t $(IMAGE) .

clean:
	rm -rf build
