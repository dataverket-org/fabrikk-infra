#!/bin/sh
# Before the artifact is pushed: the site image, built and pushed by image.sh (bin/artifact sets user and password).
exec ./image.sh --push
