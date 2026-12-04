#!/usr/bin/env bash
set -euo pipefail

build_root="${RUNNER_TEMP:?}/debian-build-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
docker_root="$build_root/docker"
work_dir="$build_root/work"
docker=(env -u DOCKER_CONTEXT docker --config "$docker_root/client" --host "unix://$docker_root/docker.sock")

case "$1" in
  build)
    docker --version
    dockerd --version
    mkdir -m 0700 -- "$build_root"
    mkdir -p "$build_root/tmp" "$work_dir"/{artifacts,tmp}
    export TMPDIR="$build_root/tmp" TMP="$build_root/tmp" TEMP="$build_root/tmp"
    install -m 0644 "$BUILD_SCRIPT" "$work_dir/build.sh"

    mkdir -p "$docker_root"/{data,exec,client}
    # Give recursive unmount a private mountpoint containing only this daemon's mounts.
    sudo mount --bind --make-private -- "$docker_root" "$docker_root"
    printf '%s\n' '{"features":{"containerd-snapshotter":false},"log-driver":"none"}' \
      > "$docker_root/daemon.json"
    # The private data and exec roots also contain Docker's managed containerd.
    # shellcheck disable=SC2024
    sudo env TMPDIR="$TMPDIR" TMP="$TMP" TEMP="$TEMP" \
      dockerd --config-file "$docker_root/daemon.json" \
      --data-root "$docker_root/data" --exec-root "$docker_root/exec" \
      --pidfile "$docker_root/dockerd.pid" --host "unix://$docker_root/docker.sock" \
      --group "$(id -gn)" --storage-driver overlay2 \
      --bridge none --iptables=false --ip6tables=false \
      --ip-forward=false --ip-masq=false --userland-proxy=false \
      > "$docker_root/dockerd.log" 2>&1 &
    for ((attempt=0; attempt<60; attempt++)); do
      if "${docker[@]}" info > /dev/null 2>&1; then break; fi
      sleep 1
    done
    if ! actual_root="$("${docker[@]}" info --format '{{.DockerRootDir}}')" || [[ "$actual_root" != "$docker_root/data" ]]; then
      cat "$docker_root/dockerd.log" >&2
      exit 1
    fi

    read -r -a env_names <<< "$BUILD_ENV_VARS"
    build_env=()
    for name in "${env_names[@]}"; do
      build_env+=(--env "$name")
    done

    # Expand the build environment inside the container.
    # shellcheck disable=SC2016
    if ! "${docker[@]}" run --rm --network host --log-driver none \
      --env DEBIAN_FRONTEND=noninteractive --env LANG=C.UTF-8 --env LC_ALL=C.UTF-8 \
      --env BUILD_ROOT=/work --env TMPDIR=/work/tmp --env TMP=/work/tmp --env TEMP=/work/tmp \
      "${build_env[@]}" --volume "$work_dir:/work" \
      debian:trixie-slim bash -c '
        set -euo pipefail
        test "$(dpkg --print-architecture)" = arm64
        exec bash /work/build.sh
      '; then
      df -h "$build_root" >&2
      exit 1
    fi

    shopt -s nullglob
    archives=("$work_dir/artifacts/"*.tar.*)
    if (( ${#archives[@]} != 1 )) || [[ ! -s "${archives[0]}" ]]; then
      printf '%s\n' '::error::Expected one release archive from the Debian build.' >&2
      exit 1
    fi
    archive="$OUTPUT_DIR/${archives[0]##*/}"
    mkdir -p "$OUTPUT_DIR"
    install -m 0644 "${archives[0]}" "$archive"
    printf 'archive=%s\n' "$archive" >> "$GITHUB_OUTPUT"
    ;;

  cleanup)
    if sudo test -f "$docker_root/dockerd.pid"; then
      daemon_pid="$(sudo cat "$docker_root/dockerd.pid")"
      if sudo kill -0 "$daemon_pid" 2>/dev/null; then
        sudo kill -TERM "$daemon_pid"
      fi
      for ((attempt=0; attempt<30; attempt++)); do
        if ! sudo kill -0 "$daemon_pid" 2>/dev/null; then break; fi
        sleep 1
      done
      if sudo kill -0 "$daemon_pid" 2>/dev/null; then
        printf '%s\n' '::error::The isolated Docker daemon did not stop.' >&2
        exit 1
      fi
    fi
    if mountpoint -q -- "$docker_root"; then
      sudo umount --recursive -- "$docker_root"
    fi
    sudo rm -rf --one-file-system -- "$build_root"
    ;;

  *)
    printf '::error::Unknown Debian build command: %s\n' "$1" >&2
    exit 1
    ;;
esac
