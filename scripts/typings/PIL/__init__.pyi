"""Typing stubs for the Pillow API used by scripts/recovery-art.py.

Pillow is a tool of the picture generation only: the generated pictures are
committed, so the build and the tests do not need it. Keeping the stubs here
lets mypy check the script without Pillow installed.
"""
