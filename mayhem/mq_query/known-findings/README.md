# Uncaught nlohmann type_error.316 on non-UTF-8 input

`project get_asset_details <path>` (`monolith_query.cpp:2358`) echoes the argument into a JSON object and calls
`dump()`. nlohmann's default `error_handler_t::strict` throws `type_error.316` on invalid UTF-8; nothing catches
it, so the tool dies with `std::terminate` (SIGABRT). Reproduce: selector byte `0xc1 % 11 == 5`
(`project get_asset_details`) followed by bytes that are not UTF-8 (`crash-project-get_asset_details`).
Fix upstream: `dump(2, ' ', false, json::error_handler_t::replace)` or catch `json::exception`.
