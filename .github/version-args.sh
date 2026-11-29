#!/bin/sh
# Prints the `flutter build` flags that stamp a release's version into the app, so the
# app's own version always matches its release tag (v1.4.2 → 1.4.2, build 10402).
# Prints nothing for a build that isn't a release (pubspec.yaml's version is used).
case "$GITHUB_REF_TYPE:$GITHUB_REF_NAME" in
  tag:v[0-9]*.[0-9]*.[0-9]*)
    v=${GITHUB_REF_NAME#v}
    a=$(echo "$v" | cut -d. -f1); b=$(echo "$v" | cut -d. -f2); c=$(echo "$v" | cut -d. -f3)
    echo "--build-name $v --build-number $((a * 10000 + b * 100 + c))"
    ;;
esac
