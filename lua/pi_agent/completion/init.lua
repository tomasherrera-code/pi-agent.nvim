-- Inline Fill-In-the-Middle (FIM) Completion facade.
-- Delegates directly to `pi_agent.completion.ghost_text` so `opts.ghost_text` and
-- `opts.completion` share a single non-duplicating `TextChangedI` timer and `<Tab>` chain.
return require("pi_agent.completion.ghost_text")
