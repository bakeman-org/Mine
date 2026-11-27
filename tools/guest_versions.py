# SPDX-License-Identifier: MIT
"""Mach-O SDK metadata for Mine's source-built guest SDK."""

SDK_VERSION = '15.6'
X86_DEPLOYMENT_TARGET = '10.13'
ARM64_DEPLOYMENT_TARGET = '11.0'


def with_macos_deployment(linker, version):
    command = list(linker)
    command[command.index('-platform_version') + 2] = version
    return command
