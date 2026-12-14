PREFIX ?= /usr
BINDIR ?= $(PREFIX)/bin
LIBDIR ?= $(PREFIX)/lib/lfspkg-py
SYSCONFDIR ?= /etc
DESTDIR ?=

.PHONY: all test install uninstall

all:
	@true

test:
	python3 -m unittest discover -s tests -p "test_*.py" -v

install:
	install -d $(DESTDIR)$(BINDIR) $(DESTDIR)$(LIBDIR)/lfspkg $(DESTDIR)$(SYSCONFDIR)/lfspkg/keys \
		$(DESTDIR)/var/lib/lfspkg $(DESTDIR)/var/cache/lfspkg/repo
	install -m 755 bin/inv $(DESTDIR)$(BINDIR)/inv
	ln -sf inv $(DESTDIR)$(BINDIR)/lfspkg
	install -m 644 lfspkg/*.py $(DESTDIR)$(LIBDIR)/lfspkg/

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/inv $(DESTDIR)$(BINDIR)/lfspkg
	rm -rf $(DESTDIR)$(LIBDIR)
