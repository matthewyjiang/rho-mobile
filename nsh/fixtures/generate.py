"""Rebuild long-session.jsonl from invented turns, without reading a session."""
import json
from pathlib import Path
from uuid import UUID

session = str(UUID(int=1))
model = dict(provider="cliproxyapi", model="anthropic/claude-opus-5-5")
options = dict(
    model=dict(current=model, auth="", available=[dict(model=model, label="Claude Opus 5.5")]),
    reasoning=dict(current="high", available=["low", "high"]),
    permission_mode=dict(current="plan", available=["plan"]), commands=[],
)
rows = [dict(daemon=dict(version="3.8.0")), dict(session=dict(
    id=session, cwd="/home/dev/code/tally", title="Compare sorting strategies",
    age_secs=0, files=[], options=options, turn=dict(took_ms=6000),
))]


def emit(event_type, **fields):
    seq = len(rows) - 2
    rows.append(dict(event=dict(session=session, seq=seq, at=1796000000000 + seq * 1000,
                                event=dict(type=event_type, **fields))))


emit("agent", id="default")
emit("started_session_defaults")
for i in range(1, 121):
    turn = str(UUID(int=i + 1))
    size = i * 1000
    case = ["short words", "mixed case", "equal counts", "repeated prefixes"][i % 4]
    emit("state", state="running", turn=turn)
    prompt = f"Batch {i}: compare both sorts on {size:,} rows with {case}."
    emit("user_message", message=f"prompt-{i}", content=[dict(type="text", text=prompt)])
    emit("thought_chunk", message=f"thought-{i}", text=f"Checking {case} before timing the sort")
    emit("tool_call", id=f"test-{i}", title="bash", kind="other", status="pending",
         display=dict(card=dict(status="running", family="file_command",
                                header=dict(kind="shell", prompt="$", command=f"cargo test batch_{i}"))))
    emit("tool_call", id=f"test-{i}", status="completed", content=[dict(type="text", text="8 passed")])
    reply = f"Both sorts agree on all {size:,} rows. The first difference in timing came from comparing names when the counts matched."
    if i % 3 == 1:
        reply += f"""

### Batch {i}

I kept the input order fixed so the second run sees exactly the same ties as the first. Sorting by count alone lets the order of the input decide which name comes first. The second comparison makes the output repeatable even when the input is shuffled.

- Read the rows once and keep their original spelling.
- Compare counts from highest to lowest.
- When two counts match, compare the names alphabetically.

```rust
fn sort_rows(rows: &mut [Row]) {{
    rows.sort_by(|a, b| {{
        b.count.cmp(&a.count)
            .then_with(|| a.name.cmp(&b.name))
    }});
}}
```

I also reversed the input and checked the entire result, not just the first five names. That catches ties at the cutoff and at the end of the list."""
    elif i % 3 == 2:
        reply += f"""

| Strategy | Rows | Median | Slowest | Peak memory | Samples |
| --- | ---: | ---: | ---: | ---: | ---: |
| Two passes | {size} | {i*3} ms | {i*4} ms | {i+6} MB | 50 |
| One pass | {size} | {i*2} ms | {i*3} ms | {i+2} MB | 50 |"""
    emit("agent_message_chunk", message=f"reply-{i}", text=reply)
    emit("turn_ended", turn=turn, outcome=dict(type="answered", text=reply, stop="end_turn"))
    emit("state", state="completed", turn=turn)

Path(__file__).with_name("long-session.jsonl").write_text(
    "".join(json.dumps(row, separators=(",", ":")) + "\n" for row in rows)
)
