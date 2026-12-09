# Architecture

Prefer immutable values and pure functions for state transitions where practical.
Minimize mutable class properties. Keep process, file, and user interface effects at clear boundaries.
Favor simple code over abstraction for its own sake.

# Control flow

Prefer early returns and continues when they make control flow clearer.
Avoid else and else if when an early exit is simpler.
