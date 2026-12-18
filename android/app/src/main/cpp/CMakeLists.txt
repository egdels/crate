# Copyright (C) 2026 Christian Kierdorf
# SPDX-License-Identifier: GPL-3.0-or-later

cmake_minimum_required(VERSION 3.22.1)
project(crateaudio C)
add_library(crateaudio SHARED mp3.c flac.c analysis.c repeats.c)
target_compile_options(crateaudio PRIVATE -O3)
# 64-bit file offsets on the 32-bit ABIs too: with off_t of 32 bits a
# file is read wrongly from 2 GB on (pread, lseek).
target_compile_definitions(crateaudio PRIVATE _FILE_OFFSET_BITS=64)
# The meter's sums have to be the Kotlin ones to the bit: no fused
# multiply-add.
set_source_files_properties(analysis.c PROPERTIES COMPILE_OPTIONS -ffp-contract=off)
# The repeats' bars are quantiles: one bit more or less moves a place
# over or under them, so the sums are the same on every ABI.
set_source_files_properties(repeats.c PROPERTIES COMPILE_OPTIONS -ffp-contract=off)
