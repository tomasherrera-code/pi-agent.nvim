-- Standard Neovim runtime bootstrap for pi-agent.nvim.
-- When managed by lazy.nvim, `require("pi_agent").setup(opts)` initializes the plugin;
-- setting `vim.g.pi_agent_auto_setup = true` auto-initializes with defaults on VimEnter.
if vim.g.loaded_pi_agent == 1 then
  return
end
vim.g.loaded_pi_agent = 1

if vim.g.pi_agent_auto_setup then
  vim.api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      if not vim.g.pi_agent_did_setup then
        require("pi_agent").setup({})
      end
    end,
  })
end
