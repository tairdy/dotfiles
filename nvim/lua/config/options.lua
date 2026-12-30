vim.api.nvim_create_autocmd("FileType", {
	pattern = { "markdown" },
	callback = function()
		vim.opt_local.spell = false
	end,
})


--autoread
vim.o.autoread = true
vim.api.nvim_create_autocmd({"FocusGained", "BufEnter"}, {
  command = "checktime",
})


--config options

vim.opt.expandtab = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 2
vim.opt.softtabstop = 2

vim.opt.number = true
vim.opt.title = true
vim.opt.autoindent = true
vim.opt.smartindent = true

vim.opt.shell = "fish"
vim.opt.encoding = "utf-8"
vim.opt.fileencoding = "utf-8"

vim.opt.wrap = true 

-- Undercurl
vim.cmd([[let &t_Cs = "\e[4:3m"]])
vim.cmd([[let &t_Ce = "\e[4:0m"]])

-- Clipboard
vim.opt.clipboard = "unnamedplus"

-- ノーマルモードに入った時だけ英数入力に(挿入・置換・コマンドライン・ターミナルから)
if vim.fn.has('mac') == 1 then
  vim.api.nvim_create_autocmd('ModeChanged', {
    pattern = { '[iRct]*:n', 't:nt' },
    callback = function()
      -- 長く動くプロセスでは入力ソースの情報が古くなるため、別プロセスで切り替える
      vim.system({ vim.v.progpath, '--clean', '--headless', '-l', vim.fn.stdpath('config') .. '/scripts/ime-ascii.lua' })
    end
  })
end

