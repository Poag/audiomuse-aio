"""Build-time guard: our supervisord.conf must run exactly upstream's programs."""

import configparser
import sys

OURS_ONLY = {'program:postgresql', 'program:bootstrap'}


def programs(path):
    parser = configparser.RawConfigParser(inline_comment_prefixes=(';',))
    with open(path) as handle:
        parser.read_file(handle)
    return {s: parser[s]['command'].removeprefix('/opt/aio/workers.sh ') for s in parser.sections() if s.startswith('program:')}


upstream = programs(sys.argv[1])
ours = {k: v for k, v in programs(sys.argv[2]).items() if k not in OURS_ONLY}
if upstream != ours:
    for name in sorted(upstream.keys() | ours.keys()):
        if upstream.get(name) != ours.get(name):
            print(f'{name}\n  upstream: {upstream.get(name)}\n  ours:     {ours.get(name)}')
    sys.exit('Upstream supervisord programs changed; update supervisord.conf and bootstrap.sh.')
