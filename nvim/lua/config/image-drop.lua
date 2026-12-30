-- markdown に画像をドラッグ&ドロップしたら、隣の assets/ にコピーして相対リンクを貼る
-- ターミナルはドロップされたファイルのパスを「貼り付け」として送ってくるので、vim.paste で受け取る

local dir_name = "assets"
local exts = { png = true, jpg = true, jpeg = true, gif = true, webp = true, svg = true, bmp = true, avif = true }
local max_len = 8192 -- これより長い貼り付けはファイルのドロップではないとみなす

local function is_image(path)
	local ext = path:match("%.(%w+)$")
	local stat = ext and exts[ext:lower()] and vim.uv.fs_stat(path)
	return stat and stat.type == "file"
end

-- "/a/b\ c.png '/d/e f.png'" のようなシェル形式の文字列を単語に分ける
local function shell_words(text)
	local words, cur, quote, i = {}, nil, nil, 1
	while i <= #text do
		local c = text:sub(i, i)
		if quote then
			if c == quote then
				quote = nil
			elseif c == "\\" and quote == '"' then
				i = i + 1
				cur = cur .. text:sub(i, i)
			else
				cur = cur .. c
			end
		elseif c == "'" or c == '"' then
			quote, cur = c, cur or ""
		elseif c == "\\" then
			i = i + 1
			cur = (cur or "") .. text:sub(i, i)
		elseif c:match("%s") then
			if cur then
				words[#words + 1] = cur
			end
			cur = nil
		else
			cur = (cur or "") .. c
		end
		i = i + 1
	end
	if cur then
		words[#words + 1] = cur
	end
	return words
end

local function to_path(word)
	if word:match("^file://") then
		return vim.uri_to_fname(word)
	end
	return (word:gsub("^~/", vim.env.HOME .. "/"))
end

-- 全部が実在する画像の時だけパスの一覧を返す
local function dropped_images(text)
	text = vim.trim(text)
	if is_image(text) then
		return { text } -- エスケープなしで届いた場合
	end
	local paths = vim.tbl_map(to_path, shell_words(text))
	for _, path in ipairs(paths) do
		if path:sub(1, 1) ~= "/" or not is_image(path) then
			return nil
		end
	end
	return #paths > 0 and paths or nil
end

-- 既存のファイルを上書きしないよう、同名があれば -1, -2 ... を付けてコピーする
local function copy_to(dir, src)
	vim.fn.mkdir(dir, "p")
	local ext = src:match("%.(%w+)$")
	-- リンクやプレビューで問題になる記号と空白は - にする (\u{202f} は macOS のスクリーンショット名に入る空白)
	local stem = vim.fs.basename(src):sub(1, -#ext - 2):gsub("\u{202f}", "-"):gsub("[%s%c()%[%]<>#?%%&'\"\\]+", "-")
	for n = 0, 999 do
		local name = ("%s%s.%s"):format(stem, n == 0 and "" or "-" .. n, ext)
		local ok, err, code = vim.uv.fs_copyfile(src, dir .. "/" .. name, { excl = true })
		if ok then
			return name
		elseif code ~= "EEXIST" then
			error(err, 0)
		end
	end
	error("同じ名前の画像が多すぎます: " .. stem, 0)
end

local function link(src)
	local file = vim.api.nvim_buf_get_name(0)
	local target = src
	if file ~= "" then
		local base = vim.fs.dirname(file)
		if vim.startswith(src, base .. "/") then
			target = src:sub(#base + 2) -- すでに md と同じフォルダ以下にあればコピーしない
		else
			target = dir_name .. "/" .. copy_to(base .. "/" .. dir_name, src)
		end
	end
	local alt = vim.fs.basename(src):gsub("%.%w+$", ""):gsub("[%[%]\\]", "\\%0")
	local url = target:gsub("[%s()<>#?%%]", function(c)
		return ("%%%02X"):format(c:byte())
	end)
	return ("![%s](%s)"):format(alt, url)
end

local function links_for(lines)
	local paths = dropped_images(table.concat(lines, "\n"))
	if not paths then
		return nil
	end
	local ok, res = pcall(vim.tbl_map, link, paths)
	if not ok then
		vim.notify("画像をコピーできませんでした: " .. res, vim.log.levels.ERROR)
		return nil
	end
	return res
end

local function accepts_drop()
	return vim.bo.filetype == "markdown" and vim.bo.modifiable and vim.api.nvim_get_mode().mode:match("^[niR]")
end

local original = vim.paste
local held -- 分割されて届く貼り付けを、ドロップかどうか判断できるまで溜めておく

vim.paste = function(lines, phase)
	if phase == -1 then
		return original(accepts_drop() and links_for(lines) or lines, -1)
	end
	if phase == 1 then
		held = accepts_drop() and { "" } or nil
	end
	if not held then
		return original(lines, phase)
	end

	held[#held] = held[#held] .. (lines[1] or "")
	vim.list_extend(held, lines, 2)
	local text = table.concat(held, "\n")
	local all = held
	if phase == 3 then
		held = nil
		return original(links_for(all) or all, -1)
	end
	-- パスで始まらない、または長いなら普通の貼り付けとして流す
	if #text > max_len or not (vim.trim(text) == "" or text:match("^%s*['\"]?[/~]") or text:match("^%s*['\"]?f")) then
		held = nil
		return original(all, 1)
	end
	return true
end
