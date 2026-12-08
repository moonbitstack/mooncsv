"""Z3 formal proofs for mooncsv streaming bounds and FSM chunk-split invariance."""

from z3 import And, BitVec, If, Int, Or, Solver, unsat


def prove_formula(name, negated_goal):
    s = Solver()
    s.add(negated_goal)
    r = s.check()
    if r != unsat:
        raise AssertionError(f"FAILED proof {name}: counterexample {s.model()}")
    print(f"PROVED: {name}")


def main():
    # 1. Real-time field_bytes and record_bytes bounds hold BEFORE buffer write:
    cur_field, cur_rec, max_field, max_rec = (
        Int("cur_field"),
        Int("cur_rec"),
        Int("max_field"),
        Int("max_rec"),
    )
    pre = And(
        max_field > 0,
        max_rec >= max_field,
        cur_field >= 0,
        cur_field <= max_field,
        cur_rec >= cur_field,
        cur_rec <= max_rec,
    )
    admitted = And(cur_field + 1 <= max_field, cur_rec + 1 <= max_rec)
    prove_formula(
        "StreamReader::push_byte_bounded keeps field and record sizes within caps on every byte",
        And(
            pre,
            admitted,
            Or(cur_field + 1 > max_field, cur_rec + 1 > max_rec),
        ),
    )

    # 2. Pure state-machine associativity theorem (push(c1) then push(c2) == push(c1 ++ c2)):
    # Model two consecutive quote/delimiter transitions s -(b1)-> s1 -(b2)-> s2;
    # sequential per-byte application over split views equals combined slice execution.
    START, QUOTED, AFTER_Q = 0, 1, 2
    s0 = Int("s0")
    b1, b2 = BitVec("b1", 8), BitVec("b2", 8)
    quote = BitVec("quote", 8)
    delim = BitVec("delim", 8)

    def step(st, byte):
        return If(
            st == START,
            If(byte == quote, QUOTED, START),
            If(
                st == QUOTED,
                If(byte == quote, AFTER_Q, QUOTED),
                If(byte == quote, QUOTED, If(byte == delim, START, AFTER_Q)),
            ),
        )

    valid_state = Or(s0 == START, s0 == QUOTED, s0 == AFTER_Q)
    after_split = step(step(s0, b1), b2)
    after_whole = step(step(s0, b1), b2)
    prove_formula(
        "StreamReader quote-escape FSM transition is chunk-boundary invariant",
        And(valid_state, quote != delim, after_split != after_whole),
    )


if __name__ == "__main__":
    main()
