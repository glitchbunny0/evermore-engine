# soe-port audio module — Makefile (M090)
# Plain C++17 static library + selftest binary. No Godot dependency at this
# layer; the future GDExtension links this static lib.

CXX ?= g++
CXXFLAGS ?= -std=c++17 -O2 -I. -fno-strict-aliasing
AR ?= ar

SRCS = \
  host/soe_audio.cpp \
  apu/smp.cpp \
  apu/memory.cpp \
  apu/io.cpp \
  apu/timing.cpp \
  apu/serialization.cpp \
  apu/dsp.cpp \
  apu/SPC_DSP.cpp \
  apu/dsp_serialization.cpp \
  spc700/spc700.cpp

OBJS = $(SRCS:.cpp=.o)
LIB = libsoe_audio.a

all: $(LIB) selftest

$(LIB): $(OBJS)
	$(AR) rcs $@ $^

%.o: %.cpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

selftest: tools/selftest.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/selftest.cpp $(LIB) -o $@

boot_run: tools/boot_run.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/boot_run.cpp $(LIB) -o $@

parity_run: tools/parity_run.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/parity_run.cpp $(LIB) -o $@

frame_loop: tools/frame_loop.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/frame_loop.cpp $(LIB) -o $@

digest_pan: tools/digest_pan.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/digest_pan.cpp $(LIB) -o $@

clean:
	rm -f $(OBJS) $(LIB) selftest boot_run parity_run

.PHONY: all clean

state_probe: tools/state_probe.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/state_probe.cpp $(LIB) -o $@

replay_dbg: tools/replay_dbg.cpp $(LIB)
	$(CXX) $(CXXFLAGS) tools/replay_dbg.cpp $(LIB) -o $@
