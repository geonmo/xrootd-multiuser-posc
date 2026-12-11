#!/bin/bash
# Build the RPM and SRPM inside an AlmaLinux 9 container (GitHub Actions).
#   SPEC            spec file path relative to the repository root
#   OSG_SERIES      OSG release series to install the repositories from (default 26-main)
#   DIST            %{dist} value, e.g. .osg26.el9
#   XROOTD_MAJOR    5 or 6 (passed to the spec as xrootd_major: dependency range, plugin suffix)
#   XROOTD_RELEASE_REPO  OSG repository to take xrootd from, e.g. osg; the newest
#                        XROOTD_MAJOR.x there is used
#   XROOTD_VERSION  build against this xrootd instead (epoch 1), e.g. 6.2.2-1.1.osg26.el9 (optional)
#   XROOTD_REPOS    extra OSG repositories to enable, e.g. osg-testing (optional)
#   OUT             directory to copy the built RPMs into (default: dist/); the files are
#                   named <name>-<version>-<release>.xrootd<major>.<arch>.rpm, and
#                   RELEASE.md there describes the build (used as the GitHub release text)
# Usage: rpm/ci-build.sh   (run from the repository root, checkout of the commit to build)
set -euo pipefail
: "${SPEC:?}" "${DIST:?}" "${XROOTD_MAJOR:?}"
OUT=${OUT:-dist}
OSG_SERIES=${OSG_SERIES:-26-main}
enable=()
for r in ${XROOTD_REPOS:-}; do enable+=(--enablerepo="$r"); done

dnf -y -q install epel-release dnf-plugins-core
dnf config-manager --set-enabled crb
dnf -y -q install "https://repo.opensciencegrid.org/osg/${OSG_SERIES}/osg-${OSG_SERIES}-el9-release-latest.rpm"

# newest released xrootd of this major, unless a version was given
if [ -z "${XROOTD_VERSION:-}" ]; then
  : "${XROOTD_RELEASE_REPO:?set XROOTD_RELEASE_REPO or XROOTD_VERSION}"
  XROOTD_VERSION=$(dnf -q "${enable[@]}" --repo="$XROOTD_RELEASE_REPO" repoquery --latest-limit 1 \
                     --qf '%{version}-%{release}' "xrootd-server-devel-${XROOTD_MAJOR}.*" | tail -1)
  if [ -z "$XROOTD_VERSION" ]; then
    echo "no xrootd ${XROOTD_MAJOR}.x in ${XROOTD_RELEASE_REPO}" >&2
    exit 1
  fi
  echo "using xrootd ${XROOTD_VERSION}, the newest ${XROOTD_MAJOR}.x in ${XROOTD_RELEASE_REPO}"
fi
if ! dnf -y -q "${enable[@]}" install git rpm-build rpmdevtools gzip \
  "xrootd-devel-1:${XROOTD_VERSION}" "xrootd-server-devel-1:${XROOTD_VERSION}" \
  "xrootd-private-devel-1:${XROOTD_VERSION}" "xrootd-server-libs-1:${XROOTD_VERSION}"; then
  # OSG moves builds between repositories (development -> testing -> release); show
  # where xrootd is now so XROOTD_VERSION / XROOTD_REPOS can be fixed
  echo "xrootd ${XROOTD_VERSION} not found with repos: ${XROOTD_REPOS:-<default>}" >&2
  dnf -q --enablerepo='osg*' --disablerepo='*minefield*' --setopt='*.skip_if_unavailable=1' \
    --showduplicates repoquery --qf '%{repoid} %{name}-%{epoch}:%{version}-%{release}' \
    xrootd-server-devel >&2 || true
  exit 1
fi
# builddep (and any later dnf call) upgrades installed packages to the newest
# version in the enabled repositories; lock xrootd to the version asked for
dnf -y -q install python3-dnf-plugin-versionlock
dnf -q versionlock add $(rpm -qa --qf '%{name}-%{epoch}:%{version}-%{release}\n' 'xrootd*')
git config --global --add safe.directory "$PWD"

defs=(--define "dist $DIST" --define "xrootd_major $XROOTD_MAJOR")
name=$(rpmspec -q --srpm "${defs[@]}" --qf '%{name}' "$SPEC")
version=$(rpmspec -q --srpm "${defs[@]}" --qf '%{version}' "$SPEC")
release=$(rpmspec -q --srpm "${defs[@]}" --qf '%{release}' "$SPEC")
echo "building ${name}-${version}-${release} (xrootd ${XROOTD_VERSION}) from $(git describe --tags --always)"

top=$(rpm --eval '%{_topdir}')
mkdir -p "$top/SOURCES"
git archive --prefix="${name}-${version}/" HEAD | gzip -7 > "$top/SOURCES/${name}-${version}.tar.gz"
dnf -y -q "${enable[@]}" builddep "${defs[@]}" "$SPEC"
rpmbuild -ba "${defs[@]}" "$SPEC"

# the installed xrootd must still be the one we asked for (builddep must not have changed it)
rpm -q --qf '%{epoch}:%{version}-%{release}\n' xrootd-server-devel | grep -qx "1:${XROOTD_VERSION}" \
  || { echo "xrootd-server-devel is $(rpm -q xrootd-server-devel), expected ${XROOTD_VERSION}" >&2; exit 1; }

# Name the files after the xrootd major they are built for: the dist tag
# (.osg26) alone does not say it.  Only the file name changes;
# the package inside keeps its name-version-release.
mkdir -p "$OUT"
rpms=()
for f in "$top"/RPMS/*/"${name}"-*.rpm "$top"/SRPMS/"${name}-${version}-${release}".src.rpm; do
  case "$f" in *-debuginfo-*|*-debugsource-*) continue;; esac
  base=$(basename "$f" .rpm)              # name-version-release.arch
  arch=${base##*.}
  dest="$OUT/${base%.*}.xrootd${XROOTD_MAJOR}.${arch}.rpm"
  cp -v "$f" "$dest"
  rpms+=("$dest")
done

# Release text: what this build was made with.
binary=$(ls "$OUT"/*.xrootd"${XROOTD_MAJOR}".x86_64.rpm | head -1)
{
  echo "## ${name} ${version}-${release} for xrootd ${XROOTD_MAJOR}"
  echo
  echo "| | |"
  echo "|---|---|"
  echo "| Source | \`$(git describe --tags --always)\` ($(git rev-parse HEAD)) |"
  echo "| Built against | xrootd \`$(rpm -q --qf '%{epoch}:%{version}-%{release}' xrootd-server-devel)\` (repositories: osg ${OSG_SERIES}${XROOTD_REPOS:+, ${XROOTD_REPOS}}) |"
  echo "| Build OS | $(cat /etc/redhat-release) |"
  echo "| Compiler | $(g++ --version | head -1) |"
  echo "| Tools | $(rpm -q --qf '%{name}-%{version}-%{release}  ' cmake rpm-build) |"
  echo "| dist | \`${DIST}\` |"
  if [ -n "${GITHUB_RUN_ID:-}" ]; then
    echo "| Workflow run | ${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID} |"
  fi
  echo
  echo "Requires (from the binary RPM):"
  echo
  echo '```'
  rpm -qp --requires "$binary" | grep -vE '^(rpmlib|lib|ld-linux|rtld)' | sort -u
  echo '```'
  echo
  echo "Files:"
  echo
  for f in "${rpms[@]}"; do echo "- \`$(basename "$f")\` (sha256 \`$(sha256sum "$f" | cut -d' ' -f1)\`)"; done
} > "$OUT/RELEASE.md"
cat "$OUT/RELEASE.md"
ls -l "$OUT"
