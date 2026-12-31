" Lightweight Vala syntax highlighting for Vim/Neovim.
if exists('b:current_syntax')
  finish
endif

syn keyword valaKeyword namespace using class struct interface enum errordomain
syn keyword valaKeyword public private protected internal static abstract virtual override
syn keyword valaKeyword async yield owned unowned weak ref out params const var
syn keyword valaKeyword signal delegate construct get set default new delete typeof sizeof
syn keyword valaKeyword this base null true false in is as
syn keyword valaConditional if else switch case
syn keyword valaRepeat for foreach while do break continue
syn keyword valaException try catch finally throw throws
syn keyword valaStatement return lock

syn keyword valaType void bool char uchar short ushort int uint long ulong
syn keyword valaType int8 uint8 int16 uint16 int32 uint32 int64 uint64
syn keyword valaType float double size_t ssize_t unichar string Object Bytes Error

syn keyword valaFrameworkType Application Component Layout Mount RenderMode RenderError
syn keyword valaFrameworkType HttpRequest HttpRoute RouteError Database DatabaseError
syn keyword valaFrameworkType Model Field TextField IntegerField BooleanField ForeignKey
syn keyword valaFrameworkType ManyToMany Query Filter EqualFilter SortOrder HavingFilter
syn keyword valaFrameworkType Migration MigrationPlan DatabaseBackup DatabaseExecutor
syn keyword valaFrameworkType FormData FormSchema FormResult FormEncoding AuthStore
syn keyword valaFrameworkType AccessPolicy AccessPrincipal AdminAuth AdminAudit
syn keyword valaFrameworkType JobQueue MediaStore MessageCatalog Translator I18n
syn keyword valaFrameworkType Observability StructuredLogger MetricsRegistry
syn keyword valaFrameworkType TestServer TestClient TestResponse TempSqliteDatabase TestPostgresDatabase

syn region valaAttribute start=/\[/ end=/\]/ contains=valaString,valaNumber
syn region valaString start=/"/ skip=/\\./ end=/"/
syn region valaVerbatimString start=/"""/ end=/"""/
syn match valaChar /'\([^'\\]\|\\.\)'/
syn match valaNumber /\<\d\+\(\.\d\+\)\?\([uUlLfF]\+\)\?\>/
syn match valaNumber /\<0[xX][0-9a-fA-F]\+\>/
syn match valaLineComment /\/\/.*$/
syn region valaBlockComment start=/\/\*/ end=/\*\//
syn match valaPreproc /^\s*#\s*\(if\|elif\|else\|endif\)\>.*$/

hi def link valaKeyword Keyword
hi def link valaConditional Conditional
hi def link valaRepeat Repeat
hi def link valaException Exception
hi def link valaStatement Statement
hi def link valaType Type
hi def link valaFrameworkType Structure
hi def link valaAttribute PreProc
hi def link valaString String
hi def link valaVerbatimString String
hi def link valaChar Character
hi def link valaNumber Number
hi def link valaLineComment Comment
hi def link valaBlockComment Comment
hi def link valaPreproc PreProc

let b:current_syntax = 'vala'
