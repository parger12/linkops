from worker.main import aggregate


def test_aggregate_counts_per_code():
    msgs = [
        (b"1-0", {b"code": b"abc"}),
        (b"2-0", {b"code": b"abc"}),
        (b"3-0", {b"code": b"xyz"}),
    ]
    assert aggregate(msgs) == {"abc": 2, "xyz": 1}


def test_aggregate_skips_malformed_entries():
    assert aggregate([(b"1-0", {b"other": b"x"})]) == {}
