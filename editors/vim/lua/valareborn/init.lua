-- Neovim integration for ValaReborn using built-in vim.lsp (no CoC, no Node.js).
local M = {}

M.config = {
  lsp = true,
  autostart = true,
  vls_cmd = { "vala-language-server" },
  build_dir = "build",
  ninja_jobs = 0, -- Set to 1 or 2 on low-RAM / modest hardware.
  check_vr_on_save = false,
}

local function find_meson_root(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr or 0)
  local start = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  local found = vim.fs.find("meson.build", { path = start, upward = true })
  if #found == 0 then
    return vim.fn.getcwd()
  end
  local dir = vim.fs.dirname(found[1])
  while true do
    local parent = vim.fs.dirname(dir)
    if parent == dir then
      break
    end
    if vim.fn.filereadable(parent .. "/meson.build") == 1 then
      dir = parent
    else
      break
    end
  end
  return dir
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
  vim.g.valareborn_lsp_enabled = M.config.lsp and 1 or 0
  vim.g.valareborn_lsp_autostart = M.config.autostart and 1 or 0
  vim.g.valareborn_vls_cmd = M.config.vls_cmd
  vim.g.valareborn_build_dir = M.config.build_dir
  vim.g.valareborn_ninja_jobs = M.config.ninja_jobs
  vim.g.valareborn_check_vr_on_save = M.config.check_vr_on_save and 1 or 0
end

local function is_vls_available()
  local cmd = M.config.vls_cmd
  return type(cmd) == "table" and #cmd > 0 and vim.fn.executable(cmd[1]) == 1
end

function M.lsp_start(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not is_vls_available() then
    vim.notify("ValaReborn : vala-language-server introuvable (mode léger sans LSP).", vim.log.levels.WARN)
    return nil
  end
  M.config.lsp = true
  vim.g.valareborn_lsp_enabled = 1
  local root_dir = find_meson_root(bufnr)
  return vim.lsp.start({
    name = "vala_ls",
    cmd = M.config.vls_cmd,
    root_dir = root_dir,
    filetypes = { "vala" },
  }, { bufnr = bufnr })
end

function M.maybe_attach()
  if vim.g.valareborn_lsp_enabled == 0 or vim.g.valareborn_lsp_autostart == 0 then
    return
  end
  if not is_vls_available() then
    return
  end
  M.lsp_start(vim.api.nvim_get_current_buf())
end

function M.lsp_stop()
  M.config.lsp = false
  vim.g.valareborn_lsp_enabled = 0
  local clients = vim.lsp.get_clients({ name = "vala_ls" })
  for _, client in ipairs(clients) do
    client:stop(true)
  end
  vim.notify("ValaReborn : vala-language-server arrêté (mode léger actif).", vim.log.levels.INFO)
end

function M.lsp_status()
  local clients = vim.lsp.get_clients({ name = "vala_ls" })
  if #clients > 0 then
    local root = clients[1].config and clients[1].config.root_dir or "?"
    vim.notify("ValaReborn LSP : actif (" .. #clients .. " client, racine : " .. root .. ")", vim.log.levels.INFO)
  elseif vim.g.valareborn_lsp_enabled == 0 then
    vim.notify("ValaReborn LSP : désactivé (mode léger sans LSP)", vim.log.levels.INFO)
  elseif not is_vls_available() then
    vim.notify("ValaReborn LSP : vala-language-server absent (mode léger)", vim.log.levels.WARN)
  else
    vim.notify("ValaReborn LSP : arrêté (lancez :ValaRebornLspStart)", vim.log.levels.INFO)
  end
end

function M.show_diagnostics()
  local bufnr = vim.api.nvim_get_current_buf()
  local diags = vim.diagnostic.get(bufnr)
  if #diags > 0 then
    vim.diagnostic.setqflist({ open = true })
  else
    vim.cmd("cwindow")
  end
end

return M
