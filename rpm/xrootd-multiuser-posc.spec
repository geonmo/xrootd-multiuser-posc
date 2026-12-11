Name: xrootd-multiuser-posc
Version: 0.3.1
Release: 2%{?dist}
Summary: Persist-on-successful-close (rename-on-close) OSS plugin for xrootd-multiuser

License: Apache-2.0
URL: https://github.com/geonmo/xrootd-multiuser-posc
# git archive v%{version} --prefix=%{name}-%{version}/ | gzip -7 > ~/rpmbuild/SOURCES/%{name}-%{version}.tar.gz
Source0: %{name}-%{version}.tar.gz

# xrootd major to build against (5 or 6): rpmbuild --define 'xrootd_major 6'
%{!?xrootd_major: %global xrootd_major 5}
%global xrootd_next_major %{lua: print(tonumber(rpm.expand("%{xrootd_major}")) + 1)}

BuildRequires: xrootd-server-devel >= 1:%{xrootd_major}
BuildRequires: xrootd-server-devel <  1:%{xrootd_next_major}
BuildRequires: cmake
BuildRequires: gcc-c++
BuildRequires: libcap-devel

Requires: xrootd-server >= 1:%{xrootd_major}
Requires: xrootd-server <  1:%{xrootd_next_major}.0.0-1
# Close() and the other handle operations must run as the mapped user,
# which xrootd-multiuser does from the KISTI-GSDC 2.2.1-1.1.2 site build on.
Requires: xrootd-multiuser >= 2.2.1-1.1.2

%description
OSS plugin stacked below xrootd-multiuser.  New files are written under a
hidden temporary name and moved to their final name only when the upload is
complete; incomplete uploads are removed, and uploads interrupted by a server
stop are cleaned up at the next startup from a journal.

%prep
%setup -q

%build
%cmake -DCMAKE_BUILD_TYPE=RelWithDebInfo
%cmake_build

%install
%cmake_install
install -d -m 1733 %{buildroot}%{_localstatedir}/spool/xrootd/posc-journal

%files
%license LICENSE
%doc README.md
%{_libdir}/libXrdMultiuserPosc-%{xrootd_major}.so
%dir %attr(1733,xrootd,xrootd) %{_localstatedir}/spool/xrootd/posc-journal

%changelog
* Fri Dec 11 2026 Geonmo Ryu <geonmo@kisti.re.kr> - 0.3.1-2
- Rebuild against xrootd 6.2.2-1.1.osg26 (OSG 26 release repository)

* Fri Dec 04 2026 Geonmo Ryu <geonmo@kisti.re.kr> - 0.3.1-1
- The final name's directory is flushed after the rename; if that fails the
  close reports the error (the published file is left in place)
- Every fsync error aborts the upload; storage that cannot flush needs
  multiuser.posc.fsync off
- An upload whose size cannot be checked (fstat fails) is no longer published
- Built against xrootd 6.2.2-1.1.osg25up

* Fri Dec 04 2026 Geonmo Ryu <geonmo@kisti.re.kr> - 0.3.0-1
- fsync(2) a completed upload before renaming it to its final name
  (multiuser.posc.fsync, default on): a successful close does not mean the
  data reached the storage; a failed flush now aborts the upload

* Wed Dec 02 2026 Geonmo Ryu <geonmo@kisti.re.kr> - 0.2.0-2
- Build against xrootd 5 or 6 (rpmbuild --define 'xrootd_major 6'); the plugin
  is libXrdMultiuserPosc-<major>.so
- Fix warnings reported with maximum compiler warning flags

* Thu Oct 22 2026 Geonmo Ryu <geonmo@kisti.re.kr> - 0.2.0-1
- On SIGTERM, close every open file (uploads and reads) with the IDs it was
  opened with before exiting, instead of letting the kernel close them as the
  daemon (Lustre rejected those closes with -13)
- Files destroyed without Close() are closed as the opening user too
- Apache-2.0 license; README wording

* Thu Oct 22 2026 Geonmo Ryu <geonmo@kisti.re.kr> - 0.1.0-1
- Initial package: rename-on-close POSC emulation for xrootd-multiuser
