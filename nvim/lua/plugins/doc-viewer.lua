-- PDF / PowerPoint viewer (Ghostty の kitty graphics protocol で表示)
-- 必要: brew install imagemagick ghostscript / brew install --cask libreoffice (pptx 用)
-- 操作: n / <Right> 次ページ, p / <Left> 前ページ, gg 先頭, G 末尾, o 外部アプリで開く

local cache_dir = vim.fn.stdpath("cache") .. "/docview"
local density = 300 -- PDF を png にするときの dpi。粗ければ上げる (重くなる)
local prefetch_pages = 5 -- 表示中ページの先を何ページ先読みするか

local function soffice()
	if vim.fn.executable("soffice") == 1 then
		return "soffice"
	end
	local app = "/Applications/LibreOffice.app/Contents/MacOS/soffice"
	if vim.fn.executable(app) == 1 then
		return app
	end
end

local function page_count(pdf)
	-- magick identify は PDF だと常に 1 を返すので ghostscript で数える
	local ps_path = pdf:gsub("[\\()]", "\\%0")
	local out = vim.fn.system({
		"gs", "-q", "-dNODISPLAY", "-dNOSAFER", "-dBATCH",
		"-c", ("(%s) (r) file runpdfbegin pdfpagecount = quit"):format(ps_path),
	})
	return tonumber(vim.trim(out):match("%d+$")) or 1
end

local function show(buf, pdf)
	local state = { page = 1, total = page_count(pdf) }

	local stat = vim.uv.fs_stat(pdf)
	local page_dir = cache_dir .. "/" .. vim.fn.sha256(pdf .. (stat and stat.mtime.sec or "")):sub(1, 12) .. "-" .. density
	vim.fn.mkdir(page_dir, "p")

	local function attach(png, page)
		if not vim.api.nvim_buf_is_valid(buf) or state.page ~= page then
			return
		end
		Snacks.image.buf.attach(buf, { src = png })
		vim.api.nvim_echo({ { ("page %d/%d"):format(page, state.total) } }, false, {})
	end

	local pending = {} ---@type table<number, boolean>
	local png_of = function(page)
		return ("%s/%d.png"):format(page_dir, page)
	end

	-- first..last ページを ghostscript で png にしてキャッシュ (magick 経由より速い)
	-- 書きかけの png を表示しないよう、一時ディレクトリに出してから rename する
	local function rasterize(first, last)
		local tmp = ("%s/tmp-%d-%d"):format(page_dir, first, last)
		vim.fn.mkdir(tmp, "p")
		for p = first, last do
			pending[p] = true
		end
		vim.system({
			"gs", "-q", "-dNOPAUSE", "-dBATCH", "-dSAFER", "-sDEVICE=png16m",
			"-r" .. density, "-dTextAlphaBits=4", "-dGraphicsAlphaBits=4",
			"-dFirstPage=" .. first, "-dLastPage=" .. last,
			"-o", tmp .. "/%d.png", pdf,
		}, {}, function(res)
			for p = first, last do
				vim.uv.fs_rename(("%s/%d.png"):format(tmp, p - first + 1), png_of(p))
			end
			vim.uv.fs_rmdir(tmp)
			vim.schedule(function()
				for p = first, last do
					pending[p] = nil
				end
				if res.code ~= 0 then
					vim.notify("PDF の描画に失敗: " .. (res.stderr or ""), vim.log.levels.ERROR)
				elseif state.page >= first and state.page <= last then
					attach(png_of(state.page), state.page)
				end
			end)
		end)
	end

	-- 現在ページの先の数ページを裏で描いておく
	local function prefetch(page)
		local first, last
		for p = page + 1, math.min(state.total, page + prefetch_pages) do
			if not pending[p] and not vim.uv.fs_stat(png_of(p)) then
				first, last = first or p, p
			end
		end
		if first then
			rasterize(first, last)
		end
	end

	local function render()
		local page = state.page
		if vim.uv.fs_stat(png_of(page)) then
			attach(png_of(page), page)
		elseif not pending[page] then
			vim.api.nvim_echo({ { ("rendering page %d/%d..."):format(page, state.total) } }, false, {})
			rasterize(page, page)
		end
		prefetch(page)
	end

	local function go(n)
		state.page = math.max(1, math.min(state.total, n))
		render()
	end

	local map = function(lhs, fn)
		vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true })
	end
	map("n", function() go(state.page + 1) end)
	map("<Right>", function() go(state.page + 1) end)
	map("p", function() go(state.page - 1) end)
	map("<Left>", function() go(state.page - 1) end)
	map("gg", function() go(1) end)
	map("G", function() go(state.total) end)
	map("o", function() vim.ui.open(vim.api.nvim_buf_get_name(buf)) end)

	render()
end

local function set_message(buf, msg)
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, { msg })
	vim.bo[buf].modifiable = false
	vim.bo[buf].modified = false
end

-- headless の LibreOffice は fontconfig でフォントを探すが、そのままだと macOS のフォントが
-- 見えず同梱の欧文フォントで描くので日本語が化ける。macOS のフォントと Windows 日本語フォントの代替を教える
local function fontconfig_file()
	local path = cache_dir .. "/fonts.conf"
	local lines = {
		'<?xml version="1.0"?>',
		'<!DOCTYPE fontconfig SYSTEM "fonts.dtd">',
		"<fontconfig>",
		"  <dir>/System/Library/Fonts</dir>",
		"  <dir>/Library/Fonts</dir>",
		"  <dir>~/Library/Fonts</dir>",
		("  <cachedir>%s/fontconfig</cachedir>"):format(cache_dir),
		-- LibreOffice は独自の代替候補から丸ゴシックを選びがちなので使わせない
		"  <selectfont><rejectfont><pattern><patelt name=\"family\"><string>Hiragino Maru Gothic ProN</string></patelt></pattern></rejectfont></selectfont>",
	}
	-- writefile は要素内の改行を NUL にするので 1 行ずつ足す
	local alias = function(families, to)
		for _, f in ipairs(families) do
			lines[#lines + 1] = ("  <alias binding=\"same\"><family>%s</family><prefer><family>%s</family></prefer></alias>"):format(f, to)
		end
	end
	alias({
		"Meiryo", "Meiryo UI", "メイリオ", "游ゴシック", "Yu Gothic", "Yu Gothic UI", "游ゴシック Medium",
		"MS Gothic", "MS PGothic", "MS UI Gothic", "ＭＳ ゴシック", "ＭＳ Ｐゴシック",
		"BIZ UDPGothic", "BIZ UDゴシック", "sans-serif",
	}, "Hiragino Sans")
	alias({ "游明朝", "Yu Mincho", "MS Mincho", "MS PMincho", "ＭＳ 明朝", "ＭＳ Ｐ明朝", "serif" }, "Hiragino Mincho ProN")
	lines[#lines + 1] = "</fontconfig>"
	vim.fn.mkdir(cache_dir, "p")
	vim.fn.writefile(lines, path)
	return path
end

local function open_office(buf, file)
	local bin = soffice()
	if not bin then
		set_message(buf, "LibreOffice が見つかりません: brew install --cask libreoffice")
		return
	end
	local stat = vim.uv.fs_stat(file)
	-- "fc" はフォント設定を入れる前の文字化けした変換キャッシュを使わないための目印
	local out_dir = cache_dir .. "/" .. vim.fn.sha256(file .. (stat and stat.mtime.sec or "") .. "fc"):sub(1, 12)
	local pdf = out_dir .. "/" .. vim.fn.fnamemodify(file, ":t:r") .. ".pdf"
	if vim.uv.fs_stat(pdf) then
		return show(buf, pdf)
	end
	set_message(buf, "PDF に変換中...")
	vim.fn.mkdir(out_dir, "p")
	local cmd = { bin, "--headless", "--convert-to", "pdf", "--outdir", out_dir, file }
	vim.system(cmd, { env = { FONTCONFIG_FILE = fontconfig_file() } }, function(res)
		vim.schedule(function()
			if res.code ~= 0 or not vim.uv.fs_stat(pdf) then
				set_message(buf, "変換に失敗しました: " .. (res.stderr or ""))
				return
			end
			show(buf, pdf)
		end)
	end)
end

local office_exts = { "pptx", "ppt", "docx", "doc", "xlsx", "xls", "odp", "odt", "ods" }

return {
	"folke/snacks.nvim",
	priority = 1000,
	lazy = false,
	opts = {
		image = {
			enabled = true,
			-- pdf はページ送りのため下の自前ハンドラで扱う
			formats = { "png", "jpg", "jpeg", "gif", "bmp", "webp", "tiff", "heic", "avif", "icns" },
		},
	},
	config = function(_, opts)
		require("snacks").setup(opts)

		local group = vim.api.nvim_create_augroup("docview", { clear = true })
		local patterns = { "*.pdf" }
		for _, ext in ipairs(office_exts) do
			patterns[#patterns + 1] = "*." .. ext
		end

		vim.api.nvim_create_autocmd("BufReadCmd", {
			group = group,
			pattern = patterns,
			callback = function(ev)
				local buf, file = ev.buf, vim.fn.fnamemodify(ev.file, ":p")
				Snacks.util.bo(buf, { buftype = "nofile", swapfile = false, modifiable = false })
				if file:lower():match("%.pdf$") then
					show(buf, file)
				else
					open_office(buf, file)
				end
			end,
		})
	end,
}
