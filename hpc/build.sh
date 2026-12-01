#!/usr/bin/env bash
# Build the sealed image: stage 1 (pinned OpenFOAM v2606 toolchain), stage 2 (solver compiled inside),
# stage 3 (runtime-only image: compiled binaries on a clean base, no compiler/toolchain; the deployable artifact).
# Outputs build/windDrivenRainFoam-<version>.sif and build/runtime/windDrivenRainFoam-<version>-runtime.sif,
# each with .sha256, sbom.spdx.json and manifest.json next to it.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${VERSION:-v2606-$(git rev-parse --short HEAD)}
TUT_REPO=${TUT_REPO:-https://github.com/OpenFOAM-BuildingPhysics/windDrivenRainFoam-tutorials}
TUT_REF=${TUT_REF:-of-com_v2106}
mkdir -p build/ctx
# root build (or set APPTAINER_BUILD="apptainer build --fakeroot" where subuid mapping is configured)
APPTAINER_BUILD=${APPTAINER_BUILD:-sudo apptainer build}
deps/fetch-sources.sh
[ -f build/openfoam-v2606.sif ] || $APPTAINER_BUILD build/openfoam-v2606.sif apptainer/openfoam-v2606.def
# solver: git-tracked sources only (no hpc/, no build products)
rm -rf build/ctx/solver && mkdir -p build/ctx/solver
(cd .. && git ls-files -- ':!hpc' ':!docs' ':!*.md' ':!.gitignore' | tar -cf - -T -) | tar -xf - -C build/ctx/solver
[ -d build/ctx/tutorials ] || git clone -q --depth 1 --branch "$TUT_REF" "$TUT_REPO" build/ctx/tutorials
SOLVER_REV=$(git rev-parse HEAD)$(git diff --quiet HEAD -- ':(top,exclude)hpc' || echo -dirty)
TUTORIALS_REV=$(git -C build/ctx/tutorials rev-parse HEAD)
OUT=build/windDrivenRainFoam-$VERSION.sif
$APPTAINER_BUILD --force \
  --build-arg SOLVER_REV="$SOLVER_REV" --build-arg TUTORIALS_REV="$TUTORIALS_REV" \
  "$OUT" apptainer/windDrivenRainFoam.def
sudo chown "$(id -u):$(id -g)" "$OUT"
(cd build && sha256sum "$(basename "$OUT")" > "$(basename "$OUT").sha256")
deps/make-sbom.sh "$OUT" "$VERSION"
# stage 3. BASE_ARCHIVE: optional `docker save` of the pinned base digest, for when the registry rate-limits pulls.
# The archive is copied into build/ first and that copy is verified against deps/lock.yaml, so the build uses the checked bytes.
mkdir -p build/runtime
RT=build/runtime/windDrivenRainFoam-$VERSION-runtime.sif RT_DEF=apptainer/windDrivenRainFoam-runtime.def
if [ -n "${BASE_ARCHIVE:-}" ]; then
  BASE_TAR=$PWD/build/runtime-base.tar
  cp -- "$BASE_ARCHIVE" "$BASE_TAR"
  deps/verify-base-archive.sh "$BASE_TAR"
  sed -e 's#^Bootstrap: docker$#Bootstrap: docker-archive#' -e "s#^From: ubuntu@sha256:.*#From: $BASE_TAR#" "$RT_DEF" > build/runtime.def
  RT_DEF=build/runtime.def
fi
$APPTAINER_BUILD --force --build-arg SOLVER_SIF="$PWD/$OUT" \
  --build-arg SOLVER_REV="$SOLVER_REV" --build-arg TUTORIALS_REV="$TUTORIALS_REV" "$RT" "$RT_DEF"
sudo chown "$(id -u):$(id -g)" "$RT"
(cd build/runtime && sha256sum "$(basename "$RT")" > "$(basename "$RT").sha256")
deps/make-sbom.sh "$RT" "$VERSION-runtime"
echo "built $OUT $RT"
