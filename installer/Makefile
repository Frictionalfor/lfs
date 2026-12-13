PREFIX ?= /usr
BINDIR ?= $(PREFIX)/bin
SBINDIR ?= $(PREFIX)/sbin
LIBDIR ?= $(PREFIX)/lib/lfs-installer-py
DESTDIR ?=

.PHONY: all test install uninstall

all:
	@true

test:
	python3 -m unittest discover -s tests -p "test_*.py" -v

install:
	install -d $(DESTDIR)$(BINDIR) $(DESTDIR)$(SBINDIR) $(DESTDIR)$(LIBDIR)/lfs_installer
	install -m 755 bin/lfs-install $(DESTDIR)$(SBINDIR)/lfs-install
	install -m 755 bin/lfs-recover $(DESTDIR)$(SBINDIR)/lfs-recover
	ln -sf ../sbin/lfs-install $(DESTDIR)$(BINDIR)/lfs-install
	ln -sf ../sbin/lfs-recover $(DESTDIR)$(BINDIR)/lfs-recover
	install -m 644 lfs_installer/*.py $(DESTDIR)$(LIBDIR)/lfs_installer/

uninstall:
	rm -f $(DESTDIR)$(BINDIR)/lfs-install $(DESTDIR)$(BINDIR)/lfs-recover \
		$(DESTDIR)$(SBINDIR)/lfs-install $(DESTDIR)$(SBINDIR)/lfs-recover
	rm -rf $(DESTDIR)$(LIBDIR)
