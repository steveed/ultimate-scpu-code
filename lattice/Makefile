# Ultimate II+L (LFE5U-25F-6BG256C) builds. Everything runs in the container;
# only programming, which needs USB, happens on the host (see README.md).
IMAGE  := u2pl-tools
DOCKER := docker run --rm -u $(shell id -u):$(shell id -g) -v $(CURDIR):/work $(IMAGE)

.PHONY: image probe memtest memtest-sim listen listen-sim scpu scpu-trial scpu-sim scpu-system-sim scpu-raster-sim clean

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

# The core shares its sources with the Cyclone build in ../quartus.
SCPU := docker run --rm -u $(shell id -u):$(shell id -g) --ulimit stack=-1 \
        -v $(CURDIR):/work -v $(abspath $(CURDIR)/..):/repo:ro $(IMAGE) make -j7 -f scpu/build.mk

scpu-trial: image
	$(SCPU) trial

scpu-sim: image
	$(SCPU) sim

scpu: image
	$(SCPU) image

scpu-system-sim: image
	$(SCPU) system-sim

scpu-raster-sim: image
	$(SCPU) raster-sim

image:
	docker build -q -t $(IMAGE) .

clean:
	rm -rf build
