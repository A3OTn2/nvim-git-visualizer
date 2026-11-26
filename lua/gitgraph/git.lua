local M = {}

function M.run(cwd, args, callback)
  local cmd = { 'git', '--no-pager', '-C', cwd, '-c', 'core.quotepath=false' }
  vim.list_extend(cmd, args)
  return vim.system(cmd, { text = true, env = { GIT_OPTIONAL_LOCKS = '0' } }, function(result)
    vim.schedule(function() callback(result) end)
  end)
end

-- Strip SGR sequences while preserving their byte ranges for Neovim highlights.
function M.parse(text)
  local lines, marks, commits = {}, {}, {}
  for raw in (text .. '\n'):gmatch('(.-)\n') do
    local hash = raw:match('\31(%x+)\31')
    raw = raw:gsub('\31%x+\31', '')
    local chunks, col, pos, color = {}, 0, 1, nil
    while pos <= #raw do
      local first, last, code = raw:find('\27%[([%d;]*)m', pos)
      local part = raw:sub(pos, first and first - 1 or #raw):gsub('[%z\1-\8\11-\31\127]', '?')
      chunks[#chunks + 1] = part
      if color and #part > 0 then
        marks[#marks + 1] = { #lines, col, col + #part, 'GitGraphColor' .. color }
      end
      col = col + #part
      if not first then break end
      if code == '' or code == '0' then color = nil end
      for n in code:gmatch('%d+') do
        n = tonumber(n)
        if n == 0 or n == 39 then color = nil
        elseif n >= 30 and n <= 37 then color = n - 30
        elseif n >= 90 and n <= 97 then color = n - 90 end
      end
      pos = last + 1
    end
    lines[#lines + 1] = table.concat(chunks)
    commits[#lines] = hash
  end
  while lines[#lines] == '' do table.remove(lines) end
  return lines, marks, commits
end

return M
