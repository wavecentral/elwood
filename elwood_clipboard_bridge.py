#!/usr/bin/env python3
# Copyright 2026 Mark A. Garcia
# SPDX-License-Identifier: ISC
"""
Elwood — Clipboard Bridge for AI.

An iTerm2 Python API script that intercepts Ctrl+V, detects clipboard images
on the Mac, transfers them to the remote server via SCP, and types an @/path
reference into the AI coding agent's prompt.

Setup:
  1. brew install pngpaste
  2. Enable iTerm2 Python API: Preferences > General > Magic > Enable Python API
  3. Install the iTerm2 Python runtime: Scripts > Manage > Install Python Runtime
  4. Copy this file to: ~/Library/Application Support/iTerm2/Scripts/AutoLaunch/
  5. iTerm2 > Settings > Keys > Key Bindings > Add:
     - Key: Ctrl+V
     - Action: Invoke Script Function...
     - Function: elwood_clipboard_bridge(session_id: id)
  6. Restart iTerm2
"""

import iterm2
import asyncio
import os
import re
import subprocess
import tempfile
import uuid


# How long to wait for SSH/SCP operations (seconds)
SSH_TIMEOUT = 5
SCP_TIMEOUT = 15


async def main(connection):
    app = await iterm2.async_get_app(connection)

    @iterm2.RPC
    async def elwood_clipboard_bridge(session_id):
        session = app.get_session_by_id(session_id)
        if not session:
            return

        # 1. Check Mac clipboard for an image
        image_path = get_clipboard_image()

        if not image_path:
            # No image in clipboard — pass through normal Ctrl+V
            await session.async_send_text("\x16")
            return

        # 2. Detect if we're in an SSH session
        remote_host = await detect_ssh_host(session)

        if not remote_host:
            # Not an SSH session — send normal Ctrl+V so the local agent
            # can handle the clipboard image natively
            await session.async_send_text("\x16")
            cleanup(image_path)
            return

        # 3. Transfer image to remote /tmp/ via SCP
        rand_id = uuid.uuid4().hex[:12]
        remote_dir = f"/tmp/.elwood-img-{rand_id}"
        remote_path = f"{remote_dir}/image.png"

        try:
            # Create remote directory
            subprocess.run(
                ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3",
                 remote_host, f"mkdir -p {remote_dir}"],
                timeout=SSH_TIMEOUT,
                check=True,
                capture_output=True,
            )

            # SCP the image
            subprocess.run(
                ["scp", "-q", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3",
                 image_path, f"{remote_host}:{remote_path}"],
                timeout=SCP_TIMEOUT,
                check=True,
                capture_output=True,
            )

            # 4. Type the @path reference into the agent's prompt
            await session.async_send_text(f"@{remote_path} ")

        except (subprocess.SubprocessError, OSError):
            # Transfer failed — fall back to normal Ctrl+V
            await session.async_send_text("\x16")
        finally:
            cleanup(image_path)

    await elwood_clipboard_bridge.async_register(connection)


def _find_pngpaste():
    """Find the pngpaste binary, checking common Homebrew paths."""
    import shutil
    path = shutil.which("pngpaste")
    if path:
        return path
    # Common Homebrew locations (Apple Silicon and Intel)
    for candidate in ("/opt/homebrew/bin/pngpaste", "/usr/local/bin/pngpaste"):
        if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
            return candidate
    return None


def get_clipboard_image():
    """
    Check the Mac clipboard for an image and save it to a temp file.

    Returns the temp file path if an image was found, or None.
    Requires `pngpaste` (brew install pngpaste).
    """
    temp_path = os.path.join(
        tempfile.gettempdir(),
        f"elwood_clip_{uuid.uuid4().hex[:8]}.png",
    )

    pngpaste = _find_pngpaste()
    if not pngpaste:
        return None

    try:
        result = subprocess.run(
            [pngpaste, temp_path],
            capture_output=True,
            timeout=3,
        )
        if result.returncode == 0 and os.path.exists(temp_path):
            # Verify the file has content (not an empty file)
            if os.path.getsize(temp_path) > 0:
                return temp_path
            os.unlink(temp_path)
    except (subprocess.SubprocessError, OSError):
        pass

    return None


async def detect_ssh_host(session):
    """
    Determine the SSH remote host for the current iTerm2 session.

    Tries multiple detection strategies in order:
    1. iTerm2 session variables (if shell integration is installed on remote)
    2. Session name/title parsing for user@host patterns
    3. Job name / command line parsing

    Returns "user@host" string or None if not an SSH session.
    """

    # Strategy 1: iTerm2 session variables (requires shell integration on remote)
    try:
        hostname = await session.async_get_variable("hostname")
        user = await session.async_get_variable("user")
        if hostname and hostname not in ("localhost", ""):
            local_hostnames = _get_local_hostnames()
            if hostname not in local_hostnames and hostname.split(".")[0] not in local_hostnames:
                return f"{user}@{hostname}" if user else hostname
    except Exception:
        pass

    # Strategy 2: Parse session name/title for user@host
    try:
        name = await session.async_get_variable("name")
        if name:
            host = _extract_ssh_host_from_text(name)
            if host:
                return host
    except Exception:
        pass

    # Strategy 3: Check if the running job is SSH
    try:
        job = await session.async_get_variable("jobName")
        if job and "ssh" in job.lower():
            # Try to parse the SSH command line for the target host
            try:
                cmd = await session.async_get_variable("commandLine")
                if cmd:
                    host = _extract_ssh_target_from_command(cmd)
                    if host:
                        return host
            except Exception:
                pass
    except Exception:
        pass

    return None


def _get_local_hostnames():
    """Get all forms of the local machine's hostname for comparison."""
    import socket
    hostnames = set()
    try:
        full = socket.gethostname()
        hostnames.add(full)
        hostnames.add(full.split(".")[0])
        try:
            fqdn = socket.getfqdn()
            hostnames.add(fqdn)
            hostnames.add(fqdn.split(".")[0])
        except Exception:
            pass
    except Exception:
        pass
    return hostnames


def _extract_ssh_host_from_text(text):
    """Extract a user@host pattern from text like a session title."""
    match = re.search(r"([\w._-]+@[\w._-]+)", text)
    if match:
        candidate = match.group(1)
        # Filter out email-like patterns
        if not candidate.endswith((".com", ".org", ".net", ".io")):
            return candidate
    return None


def _extract_ssh_target_from_command(cmd):
    """
    Extract the target host from an SSH command string.

    Handles patterns like:
      ssh user@host
      ssh -p 22 user@host
      ssh host
      ssh -J jumphost user@finalhost
    """
    # Remove the leading "ssh" command
    cmd = cmd.strip()
    if not cmd.lower().startswith("ssh"):
        return None

    # Split into parts and find the target (last non-option argument)
    parts = cmd.split()
    skip_next = False
    candidates = []

    for i, part in enumerate(parts[1:], 1):
        if skip_next:
            skip_next = False
            continue
        if part.startswith("-"):
            # Options that take an argument
            if part in ("-p", "-l", "-i", "-o", "-J", "-F", "-L", "-R",
                        "-D", "-W", "-w", "-E", "-S", "-b", "-c", "-m"):
                skip_next = True
            continue
        candidates.append(part)

    if candidates:
        # The last candidate is typically the hostname/user@host
        return candidates[-1]

    return None


def cleanup(path):
    """Silently remove a temp file."""
    try:
        if path and os.path.exists(path):
            os.unlink(path)
    except OSError:
        pass


iterm2.run_forever(main)
