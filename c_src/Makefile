# The NIF is built by rebar3 through pc (see port_specs in rebar.config).
# This only builds the standalone memory test and runs it under valgrind.

BASEDIR := $(abspath $(CURDIR)/..)
MEMTEST_OUTPUT ?= $(BASEDIR)/_build/memory_test

UNAME_SYS := $(shell uname -s)
ifeq ($(UNAME_SYS), FreeBSD)
	PSOURCES = prometheus_process_info_freebsd.cc
else ifeq ($(UNAME_SYS), Linux)
	PSOURCES = prometheus_process_info_linux.cc
endif

CXXEFLAGS += -D__STANDALONE_TEST__ -std=c++11 -Wall

.PHONY: memory-test

memory-test:
	@mkdir -p $(BASEDIR)/_build/
	$(CXX) $(CXXEFLAGS) prometheus_process_info_mt.cc $(PSOURCES) -lstdc++ -o $(MEMTEST_OUTPUT)
	valgrind --leak-check=full --error-exitcode=1 $(MEMTEST_OUTPUT) 2
