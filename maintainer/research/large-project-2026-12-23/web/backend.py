"""Start the project's e2e backend of the current tree with a working websocket.

Run in <tree>/src-ui. The original e2e/backend.py has no websocket server, so a page can never
show a change without a reload. Everything else, the data included, stays as in the project.
"""

import os
import sys
from pathlib import Path

sys.path[0] = str(Path.cwd() / "e2e")  # not this folder: the names are equal
import backend  # noqa: E402

original = backend.configure_environment


def configure_environment(instance_root):
    original(instance_root)
    os.environ["PAPERLESS_CHANNELS_BACKEND"] = "channels_redis.pubsub.RedisPubSubChannelLayer"
    from django.conf import settings

    settings.INSTALLED_APPS.insert(0, "daphne")


backend.configure_environment = configure_environment
backend.main()
