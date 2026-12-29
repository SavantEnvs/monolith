# base64_decode signed shift overflow

`base64_decode` (`Tools/MonolithQuery/monolith_query.cpp:2488`) keeps its bit accumulator in an `int` and never
masks it: `buf = (buf << 6) | v`. After 5 characters the shift overflows a signed int, which is undefined
behaviour. Any `--cursor=<base64 of 6+ chars>` triggers it (`base64-shift/crash-notjson`, run with the
`mq_cursor-standalone` built without the relaxation). In practice it wraps, so the decoded bytes are right.
Fix upstream: `buf = ((buf << 6) | v) & 0xFFFF;` (or use `uint32_t`).
mq_cursor is therefore built with `-fno-sanitize=shift-base` (everything else stays halting).
