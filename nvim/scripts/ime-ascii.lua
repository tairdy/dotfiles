-- macOSの入力ソースを英数(ABCなど)に切り替える。
-- 使い方: nvim --clean --headless -l ime-ascii.lua
-- キー送信ではなくAPIで切り替えるため、アクセシビリティ等の許可は不要。
local ffi = require('ffi')
ffi.cdef([[
typedef const void* CFTypeRef;
CFTypeRef TISCopyCurrentASCIICapableKeyboardInputSource(void);
int TISSelectInputSource(CFTypeRef source);
]])
local carbon = ffi.load('/System/Library/Frameworks/Carbon.framework/Carbon')
carbon.TISSelectInputSource(carbon.TISCopyCurrentASCIICapableKeyboardInputSource())
