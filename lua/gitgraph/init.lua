local M = {}
local git = require('gitgraph.git')
local ns = vim.api.nvim_create_namespace('gitgraph')
local config = { max_count = 500, window = 'tab' }
local state

local function notify(message)
  vim.notify('GitGraph: ' .. message, vim.log.levels.WARN)
end

local function colors()
  local links = { 'Comment', 'DiagnosticError', 'DiagnosticOk', 'DiagnosticWarn', 'Function', 'Statement', 'Special', 'Normal' }
  for i, link in ipairs(links) do
    vim.api.nvim_set_hl(0, 'GitGraphColor' .. (i - 1), { default = true, link = link })
  end
end

function M.setup(opts)
  opts = opts or {}
  if opts.max_count ~= nil then
    assert(type(opts.max_count) == 'number' and opts.max_count >= 1 and opts.max_count % 1 == 0, 'max_count must be a positive integer')
  end
  if opts.window then assert(vim.tbl_contains({ 'tab', 'split', 'vsplit' }, opts.window), 'window must be tab, split or vsplit') end
  config = vim.tbl_extend('force', config, opts)
  colors()
end

local function alive(s)
  return state == s and vim.api.nvim_buf_is_valid(s.buf)
end

local function write(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
end

local function header(s)
  return {
    ' GitGraph  ·  ' .. s.root,
    (' %s  ·  limit %d  |  <Enter> details  b branches  a all  r refresh  + more  y hash  q close'):format(s.ref or 'All branches', s.limit),
    '',
  }
end

function M.refresh()
  local s = state
  if not s or not alive(s) then return end
  s.generation = s.generation + 1
  local generation = s.generation
  if s.job then s.job:kill(15) end
  local args = {
    '-c', 'log.showSignature=false', '-c', 'log.graphColors=red,green,yellow,blue,magenta,cyan',
    'log', '--graph', '--color=always', '--decorate=short', '--date=short', '--topo-order',
    '--max-count=' .. s.limit,
    '--format=%x1f%H%x1f%C(yellow)%h%C(reset) %C(auto)%d%C(reset) %s %C(black bold)· %an · %ad%C(reset)',
  }
  if s.ref then
    args[#args + 1] = s.ref
  else
    args[#args + 1] = '--all'
    -- Include a detached HEAD alongside named branches when it exists.
    if s.has_head then args[#args + 1] = 'HEAD' end
  end
  args[#args + 1] = '--'
  s.job = git.run(s.root, args, function(result)
    if not alive(s) or generation ~= s.generation then return end
    s.job = nil
    if result.code ~= 0 then
      write(s.buf, vim.list_extend(header(s), { 'Git error: ' .. vim.trim(result.stderr):gsub('\n', ' ') }))
      return
    end
    local lines, marks, commits = git.parse(result.stdout)
    local prefix = header(s)
    s.commits = {}
    for row, hash in pairs(commits) do s.commits[row + #prefix] = hash end
    if #lines == 0 then lines = { 'No commits yet.' } end
    write(s.buf, vim.list_extend(prefix, lines))
    vim.api.nvim_buf_clear_namespace(s.buf, ns, 0, -1)
    for _, mark in ipairs(marks) do
      vim.api.nvim_buf_add_highlight(s.buf, ns, mark[4], mark[1] + 3, mark[2], mark[3])
    end
    vim.api.nvim_buf_add_highlight(s.buf, ns, 'Title', 0, 0, -1)
    vim.api.nvim_buf_add_highlight(s.buf, ns, 'Comment', 1, 0, -1)
  end)
end

local function selected()
  if not state or vim.api.nvim_get_current_buf() ~= state.buf then return end
  return state.commits[vim.api.nvim_win_get_cursor(0)[1]]
end

function M.show_commit()
  local hash, s = selected(), state
  if not hash then return end
  vim.cmd('botright split')
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(0, buf)
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].filetype = 'git'
  write(buf, { 'Loading ' .. hash .. '…' })
  vim.keymap.set('n', 'q', '<Cmd>close<CR>', { buffer = buf, silent = true })
  local job = git.run(s.root, { '-c', 'log.showSignature=false', 'show', '--no-ext-diff', '--no-textconv', '--color=never', '--format=fuller', '--stat', '--patch', hash, '--' }, function(result)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    local text = result.code == 0 and result.stdout or result.stderr
    write(buf, vim.split(text, '\n', { trimempty = false }))
  end)
  vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, once = true, callback = function() job:kill(15) end })
end

function M.branches()
  local s = state
  if not s or not alive(s) then return end
  git.run(s.root, { 'for-each-ref', '--sort=refname', '--format=%(refname)', 'refs/heads', 'refs/remotes', 'refs/tags' }, function(result)
    if not alive(s) then return end
    if result.code ~= 0 then notify(vim.trim(result.stderr)); return end
    local refs = { 'All branches' }
    vim.list_extend(refs, vim.split(result.stdout, '\n', { trimempty = true }))
    vim.ui.select(refs, { prompt = 'GitGraph: history (does not checkout)', format_item = function(ref)
      return ref:gsub('^refs/heads/', ''):gsub('^refs/remotes/', 'remote: '):gsub('^refs/tags/', 'tag: ')
    end }, function(ref)
      if not ref or not alive(s) then return end
      s.ref = ref ~= 'All branches' and ref or nil
      M.refresh()
    end)
  end)
end

function M.open(opts)
  opts = opts or {}
  if vim.fn.has('nvim-0.10') == 0 then notify('Neovim 0.10+ is required'); return end
  if vim.fn.executable('git') == 0 then notify('Git executable not found'); return end
  if opts.ref and (opts.ref:sub(1, 1) == '-' or opts.ref:find('[\r\n]')) then notify('Invalid ref'); return end
  colors()
  local cwd = opts.cwd
  if not cwd then
    local name = vim.api.nvim_buf_get_name(0)
    cwd = vim.bo.buftype == '' and name ~= '' and vim.fn.fnamemodify(name, ':p:h') or vim.fn.getcwd()
  end
  M._request = (M._request or 0) + 1
  local request = M._request
  git.run(cwd, { 'rev-parse', '--show-toplevel' }, function(result)
    if request ~= M._request then return end
    if result.code ~= 0 then notify(vim.trim(result.stderr)); return end
    local root = vim.trim(result.stdout)
    git.run(root, { 'rev-parse', '--verify', 'HEAD' }, function(head)
      if request ~= M._request then return end
      if state and alive(state) then
        local win = vim.fn.bufwinid(state.buf)
        if win ~= -1 then vim.api.nvim_set_current_win(win) else vim.cmd('tabnew'); vim.api.nvim_win_set_buf(0, state.buf) end
        if state.job then state.job:kill(15) end
      else
        vim.cmd(config.window == 'tab' and 'tabnew' or config.window == 'split' and 'botright new' or 'botright vnew')
        vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(false, true))
      end
      local buf = vim.api.nvim_get_current_buf()
      local s = { buf = buf, root = root, ref = opts.ref, limit = config.max_count, generation = 0, commits = {}, has_head = head.code == 0 }
      state = s
      vim.bo[buf].bufhidden = 'wipe'
      vim.bo[buf].filetype = 'gitgraph'
      vim.bo[buf].swapfile = false
      vim.wo.wrap = false
      vim.wo.number = false
      vim.wo.relativenumber = false
      vim.wo.signcolumn = 'no'
      vim.wo.foldenable = false
      local maps = {
        ['<CR>'] = M.show_commit, b = M.branches, r = M.refresh,
        a = function() s.ref = nil; M.refresh() end,
        ['+'] = function() s.limit = s.limit + config.max_count; M.refresh() end,
        y = function() local hash = selected(); if hash then vim.fn.setreg('"', hash); vim.notify('Copied ' .. hash) end end,
        q = function() vim.api.nvim_buf_delete(buf, { force = true }) end,
      }
      for key, action in pairs(maps) do vim.keymap.set('n', key, action, { buffer = buf, silent = true, nowait = true }) end
      vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, once = true, callback = function()
        if s.job then s.job:kill(15) end
      end })
      write(buf, vim.list_extend(header(s), { 'Loading…' }))
      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      M.refresh()
    end)
  end)
end

return M
