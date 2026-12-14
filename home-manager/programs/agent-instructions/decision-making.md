# Decisions

Make the smallest complete change. Fix the cause and preserve error,
safety, concurrency and cleanup guarantees. Add checks or recovery only
for concrete failure modes that existing code misses.

Test observable behavior. Add a blocking check only when failure should
stop the operation. Pin hashes only when exact content is required.

Resolve routine choices from local precedent. Group questions about unresolved
decisions that affect behavior, scope, authorization or irreversible actions.
