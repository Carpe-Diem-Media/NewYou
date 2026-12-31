"""Process environment for Git histories owned by disposable test fixtures only.

Never use this environment to create, review or publish a delivery commit.
The real checkout and its signing requirements remain outside this helper.
"""

import os


def fixture_git_environment() -> dict[str, str]:
    """Keep only tool lookup/locale/temp settings; suppress host Git config and hooks."""
    allowed = ("PATH", "HOME", "LANG", "LC_ALL", "LC_CTYPE", "TMPDIR")
    env = {key: os.environ[key] for key in allowed if key in os.environ}
    env.update(
        GIT_CONFIG_NOSYSTEM="1",
        GIT_CONFIG_GLOBAL=os.devnull,
        GIT_CONFIG_COUNT="2",
        GIT_CONFIG_KEY_0="commit.gpgsign",
        GIT_CONFIG_VALUE_0="false",
        GIT_CONFIG_KEY_1="core.hooksPath",
        GIT_CONFIG_VALUE_1=os.devnull,
        GIT_TERMINAL_PROMPT="0",
    )
    return env
