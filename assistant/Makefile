CXX ?= g++
CXXFLAGS ?= -std=c++20 -O2 -Wall -Wextra -Werror -Iinclude
LDFLAGS ?= -lcrypto

SRCS := src/audit.cpp src/policy_engine.cpp src/tools.cpp src/broker.cpp src/model_voice.cpp src/config.cpp
OBJS := $(SRCS:src/%.cpp=build/%.o)

PREFIX ?= /usr
DESTDIR ?=

.PHONY: all test install clean

all: build/inator-ai

build:
	mkdir -p build

build/%.o: src/%.cpp include/inator_ai.hpp | build
	$(CXX) $(CXXFLAGS) -c $< -o $@

build/inator-ai: $(OBJS) src/main.cpp | build
	$(CXX) $(CXXFLAGS) $(OBJS) src/main.cpp -o $@ $(LDFLAGS)

build/test_assistant: $(OBJS) tests/test_assistant.cpp | build
	$(CXX) $(CXXFLAGS) $(OBJS) tests/test_assistant.cpp -o $@ $(LDFLAGS)

test: build/test_assistant build/inator-ai
	./build/test_assistant

install: build/inator-ai
	install -Dm755 build/inator-ai $(DESTDIR)$(PREFIX)/bin/inator-ai
	install -Dm644 policy/policy.toml $(DESTDIR)/etc/inator-assistant/policy/policy.toml
	install -Dm644 policy/privileged.toml $(DESTDIR)/etc/inator-assistant/policy/privileged.toml

clean:
	rm -rf build
