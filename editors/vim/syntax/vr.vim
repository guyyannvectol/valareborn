" Syntax highlighting for ValaReborn declarative pages (.vr).
if exists('b:current_syntax')
  finish
endif

" Base HTML highlighting for page markup.
runtime! syntax/html.vim
unlet! b:current_syntax

" Embed Vala syntax for @code { ... } blocks and {{ ... }} interpolations.
syn include @vrVala syntax/vala.vim
unlet! b:current_syntax

" Header directives at start of line.
syn match vrDirective /^@\(component\|page\|title\|rendermode\|prerender\|state\|factory\)\>/ nextgroup=vrDirectiveArg skipwhite
syn match vrDirectiveArg /[^\n]\+/ contained contains=vrRenderMode,vrBool,vrString,vrIdent
syn keyword vrRenderMode Static InteractiveServer InteractiveWebAssembly InteractiveAuto contained
syn keyword vrBool true false contained
syn region vrString start=/"/ skip=/\\./ end=/"/ contained
syn match vrIdent /\<[A-Za-z_][A-Za-z0-9_]*\>/ contained

" Control-flow directives in template markup.
syn match vrControl /^\s*@\(if\|else\|endif\|foreach\|endforeach\)\>/ nextgroup=vrControlExpr skipwhite
syn match vrControlExpr /[^\n]\+/ contained contains=@vrVala,vrInKeyword
syn keyword vrInKeyword in contained

" Declarative event and two-way binding attributes inside HTML tags.
syn match vrEventAttr /@\(onclick\|onsubmit\|bind:input\|bind:after\|bind\)\>/ containedin=htmlTag

" Vala interpolations {{ ... }} inside text and attribute values.
syn region vrInterpolation matchgroup=vrDelimiter start=/{{/ end=/}}/ contains=@vrVala containedin=ALLBUT,vrCodeBlock

" Embedded Vala @code { ... } block.
syn region vrCodeBlock matchgroup=vrDirective start=/^@code\s*{/ end=/^}\s*$/ contains=@vrVala fold

hi def link vrDirective PreProc
hi def link vrRenderMode Constant
hi def link vrBool Boolean
hi def link vrString String
hi def link vrIdent Identifier
hi def link vrControl Conditional
hi def link vrInKeyword Keyword
hi def link vrEventAttr Special
hi def link vrDelimiter Delimiter

let b:current_syntax = 'vr'
