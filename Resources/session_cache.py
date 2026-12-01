from collections import OrderedDict
from functools import wraps
from weakref import WeakSet

RECENT_SECONDS = 72 * 3600
_caches = WeakSet()
_generation = 0


def snapshot_cache(limit):
    def decorate(reader):
        entries = OrderedDict()

        @wraps(reader)
        def cached(key, *version):
            old = entries.get(key)
            value = old[1] if old and old[0] == version else reader(key, *version)
            entries[key] = (version, value, _generation)
            entries.move_to_end(key)
            if len(entries) > limit:
                entries.popitem(last=False)
            return value

        def release():
            for key in [k for k, row in entries.items() if row[2] != _generation]:
                del entries[key]

        cached.release_unused = release
        _caches.add(cached)
        return cached
    return decorate


def release_unused():
    global _generation
    for reader in _caches:
        reader.release_unused()
    _generation += 1
