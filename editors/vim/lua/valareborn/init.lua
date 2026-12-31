-- Neovim integration for ValaReborn using built-in vim.lsp (no CoC, no Node.js).
-- Supports both .vala (via vala-language-server) and .vr (via tools/vr-lsp.py).
local M = {}

M.config = {
  lsp = true,
  vr_lsp = true,
  autostart = true,
  vls_cmd = { "vala-language-server" },
  vr_lsp_cmd = nil, -- Auto-detected via tools/vr-lsp.py or /usr/share/valareborn/vr-lsp.py
  vr_lsp_light_diagnostics = false, -- Set to true on modest hardware (valac on open/save only)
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
  vim.g.valareborn_vr_lsp_enabled = M.config.vr_lsp and 1 or 0
  vim.g.valareborn_lsp_autostart = M.config.autostart and 1 or 0
  vim.g.valareborn_vls_cmd = M.config.vls_cmd
  if M.config.vr_lsp_cmd then
    vim.g.valareborn_vr_lsp_cmd = M.config.vr_lsp_cmd
  end
  vim.g.valareborn_vr_lsp_light_diagnostics = M.config.vr_lsp_light_diagnostics and 1 or 0
  vim.g.valareborn_build_dir = M.config.build_dir
  vim.g.valareborn_ninja_jobs = M.config.ninja_jobs
  vim.g.valareborn_check_vr_on_save = M.config.check_vr_on_save and 1 or 0
end

local function is_vls_available()
  local cmd = M.config.vls_cmd
  return type(cmd) == "table" and #cmd > 0 and vim.fn.executable(cmd[1]) == 1
end

local function resolve_vr_lsp_cmd(root_dir)
  if type(M.config.vr_lsp_cmd) == "table" and #M.config.vr_lsp_cmd > 0 then
    return M.config.vr_lsp_cmd
  end
  local cmd = vim.fn["valareborn#vr_lsp_cmd"](root_dir)
  if type(cmd) == "table" and #cmd > 0 then
    return cmd
  end
  return nil
end

function M.lsp_start(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local ft = vim.bo[bufnr].filetype
  local root_dir = find_meson_root(bufnr)

  if ft == "vr" then
    local cmd = resolve_vr_lsp_cmd(root_dir)
    if not cmd or vim.fn.executable(cmd[1]) ~= 1 then
      vim.notify("ValaReborn : pont LSP .vr (vr-lsp.py) introuvable (mode léger actif).", vim.log.levels.WARN)
      return nil
    end
    M.config.lsp = true
    M.config.vr_lsp = true
    vim.g.valareborn_lsp_enabled = 1
    vim.g.valareborn_vr_lsp_enabled = 1
    return vim.lsp.start({
      name = "valareborn_vr_ls",
      cmd = cmd,
      root_dir = root_dir,
      filetypes = { "vr" },
    }, { bufnr = bufnr })
  end

  if not is_vls_available() then
    vim.notify("ValaReborn : vala-language-server introuvable (mode léger sans LSP).", vim.log.levels.WARN)
    return nil
  end
  M.config.lsp = true
  vim.g.valareborn_lsp_enabled = 1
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
  local bufnr = vim.api.nvim_get_current_buf()
  local ft = vim.bo[bufnr].filetype
  if ft == "vr" then
    if vim.g.valareborn_vr_lsp_enabled == 0 then
      return
    end
    local root_dir = find_meson_root(bufnr)
    local cmd = resolve_vr_lsp_cmd(root_dir)
    if not cmd or vim.fn.executable(cmd[1]) ~= 1 then
      return
    end
    M.lsp_start(bufnr)
    return
  end
  if not is_vls_available() then
    return
  end
  M.lsp_start(bufnr)
end

function M.lsp_stop()
  M.config.lsp = false
  vim.g.valareborn_lsp_enabled = 0
  for _, name in ipairs({ "vala_ls", "valareborn_vr_ls" }) do
    local clients = vim.lsp.get_clients({ name = name })
    for _, client in ipairs(clients) do
      client:stop(true)
    end
  end
  vim.notify("ValaReborn : serveurs LSP arrêtés (mode léger actif).", vim.log.levels.INFO)
end

function M.lsp_status()
  local vala_clients = vim.lsp.get_clients({ name = "vala_ls" })
  local vr_clients = vim.lsp.get_clients({ name = "valareborn_vr_ls" })
  local total = #vala_clients + #vr_clients
  if total > 0 then
    local parts = {}
    if #vala_clients > 0 then
      table.insert(parts, "vala_ls=" .. #vala_clients)
    end
    if #vr_clients > 0 then
      table.insert(parts, "valareborn_vr_ls=" .. #vr_clients)
    end
    local first = vala_clients[1] or vr_clients[1]
    local root = first.config and first.config.root_dir or "?"
    vim.notify("ValaReborn LSP : actif (" .. table.concat(parts, ", ") .. ", racine : " .. root .. ")", vim.log.levels.INFO)
  elseif vim.g.valareborn_lsp_enabled == 0 then
    vim.notify("ValaReborn LSP : désactivé (mode léger sans LSP)", vim.log.levels.INFO)
  elseif not is_vls_available() and not resolve_vr_lsp_cmd(find_meson_root(0)) then
    vim.notify("ValaReborn LSP : aucun serveur trouvé (mode léger)", vim.log.levels.WARN)
  else
    vim.notify("ValaReborn LSP : arrêté (lancez :ValaRebornLspStart)", vim.log.levels.INFO)
  end
end

function M.show_diagnostics()
  local bufnr = vim.api.nvim_get_current_buf()
  local diags = vim.diagnostic.get(bufnr)
  if #diags > 0 then
    vim.diagnostic.setqflist({ open = true })
  elseif vim.bo[bufnr].filetype == "vr" then
    vim.fn["valareborn#check_vr"]()
  else
    vim.cmd("cwindow")
  end
end

return M
