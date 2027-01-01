unit GuiLang;

{ ytool-gui's texts in its languages (0.9.9g): English, Spanish, Portuguese
  and Russian, chosen from the system's language at start and switchable
  from the window. A new language is one more column in Texts and one more
  name in LangNames. What ytool itself prints (the log, analyze's report)
  stays as ytool writes it. }

{$mode objfpc}{$H+}
{$codepage utf8}

interface

type
  TLang = (lgEn, lgEs, lgPt, lgRu);

  TStr = (
    sTabPack, sTabUnpack, sTabAnalyze, sLanguage,
    sPackIn, sSaveAs, sBrowse, sFolder,
    sDetect, sDetectHint,
    sGrpDeflate, sGrpJpeg, sGrpZstd, sGrpLzma, sGrpLzo, sGrpWav,
    sHZlib, sHPreflate, sHLibdeflate, sHPng, sHPpa, sHPja, sHBrunsli, sHZstd, sHLz4,
    sHLz4hc, sHLz4f, sHUnity, sHLzma, sHLzip, sHLzo1x, sHLzo1c, sHLzo2a, sHFlac, sHWavpack, sHFsb, sHPmpa, sHPoa,
    sNoLibrary,
    sRepeated,
    sDepthHint, sOther, sOtherHint,
    sUnIn, sUnOut, sOptions, sAnIn, sAnAbout,
    sCommand, sCopy, sBtnPack, sBtnUnpack, sBtnAnalyze, sBtnCancel,
    sReady, sPacking, sPackingOf, sUnpacking, sUnpackingOf, sTrying, sAnalyzing,
    sDone, sDoneSizes, sSavedAs, sCancelled, sFailed, sTicked, sNothingHelps,
    sChooseFirst, sTickOne, sDetectFile, sExists, sStillWorking, sNoYtool,
    sFilterYtp, sFilterAll,
    sTabTools, sWhatToDo, sActFind, sActExtract, sActErase, sActReplace, sActPutBack,
    sDescFind, sDescExtract, sDescErase, sDescReplace, sDescPutBack,
    sFStreams, sFOriginal, sFMapOut, sFMapIn, sFOutFolder, sFOldFolder, sFNewFolder,
    sFTarget, sKeepOriginal, sInPlace, sCopying, sBtnRun, sWorking, sFilterMap,
    sInShort, sOutShort, sSecCodecs, sMoreCodecs, sMoreHint, sSecFinal, sLevel,
    sHighX, sDict, sOverlap, sAuto, sZsBy, sZsLevels, sZsAlgo, sBlock, sAlgo,
    sProgram, sProgHint, sOff, sDdMem, sMethod, sSrepParams, sSrepHint, sSeed,
    sSeedHint, sOsrepParams, sDedupMem, sFullScan, sSecAdv, sScanBlock, sLowMem,
    sPriority, sPrefetch, sDecBlock, sOptimise, sPatchAll, sVerbose,
    sPatchDiff, sRule, sXDir, sXFail, sCfg, sThreadsT, sDepthD, sSplitC, sUnProg,
    sSecUnpack, sSecTool, sSecReport, sSecMem, sStageWith, sStageDedup,
    sStageFinal, sStagePrecomp, sInstallTime, sInstallHint,
    sChooseOutput, sNoCodec, sSameFile, sInsideInput, sNotReplaced, sMapLeft,
    sExistAll);

const
  LangCodes: array[TLang] of string = ('en', 'es', 'pt', 'ru');
  LangNames: array[TLang] of string = ('English', 'Español', 'Português', 'Русский');

var
  Lang: TLang = lgEn;

// the text in the current language
function L(S: TStr): string;
// the system's language, when it is one of these; English otherwise
function SystemLang: TLang;
function LangFromCode(const Code: string; Default: TLang): TLang;

implementation

uses
  SysUtils, gettext;

const
  Texts: array[TStr, TLang] of string = (
    // sTabPack
    ('  Pack  ', '  Empaquetar  ', '  Empacotar  ', '  Упаковать  '),
    // sTabUnpack
    ('  Unpack  ', '  Desempaquetar  ', '  Desempacotar  ', '  Распаковать  '),
    // sTabAnalyze
    ('  Analyze  ', '  Analizar  ', '  Analisar  ', '  Анализ  '),
    // sLanguage
    ('Language', 'Idioma', 'Idioma', 'Язык'),
    // sPackIn
    ('File or folder to pack (or drop it on the window)',
     'Archivo o carpeta a empaquetar (o arrástralo a la ventana)',
     'Arquivo ou pasta para empacotar (ou arraste-o para a janela)',
     'Файл или папка для упаковки (или перетащите в окно)'),
    // sSaveAs
    ('Save as', 'Guardar como', 'Salvar como', 'Сохранить как'),
    // sBrowse
    ('Browse...', 'Examinar...', 'Procurar...', 'Обзор...'),
    // sFolder
    ('Folder...', 'Carpeta...', 'Pasta...', 'Папка...'),
    // sDetect
    ('Detect for this input', 'Detectar para esta entrada', 'Detectar para esta entrada', 'Определить для этого ввода'),
    // sDetectHint
    ('tries every codec on the file or folder and ticks the ones that help',
     'prueba cada códec en el archivo o la carpeta y marca los que sirven',
     'testa cada codec no arquivo ou pasta e marca os que ajudam',
     'пробует каждый кодек на файле или папке и отмечает полезные'),
    // sGrpDeflate
    ('Deflate - zip, png, pdf, docx, apk, gzip...', 'Deflate: zip, png, pdf, docx, apk, gzip...',
     'Deflate: zip, png, pdf, docx, apk, gzip...', 'Deflate: zip, png, pdf, docx, apk, gzip...'),
    // sGrpJpeg
    ('JPEG photos', 'Fotos JPEG', 'Fotos JPEG', 'Фото JPEG'),
    // sGrpZstd
    ('Zstandard and LZ4', 'Zstandard y LZ4', 'Zstandard e LZ4', 'Zstandard и LZ4'),
    // sGrpLzma
    ('LZMA and lzip', 'LZMA y lzip', 'LZMA e lzip', 'LZMA и lzip'),
    // sGrpLzo
    ('LZO', 'LZO', 'LZO', 'LZO'),
    // sGrpWav
    ('Audio (WAV, FMOD banks, MP3)', 'Audio (WAV, bancos de FMOD, MP3)', 'Áudio (WAV, bancos do FMOD, MP3)', 'Аудио (WAV, банки FMOD, MP3)'),
    // sHZlib
    ('fast, for most deflate', 'rápido, para casi todo deflate', 'rápido, para quase todo deflate',
     'быстрый, для большинства deflate'),
    // sHPreflate
    ('any deflate encoder, slower', 'cualquier compresor deflate, más lento', 'qualquer compressor deflate, mais lento',
     'любой кодировщик deflate, медленнее'),
    // sHLibdeflate
    ('libdeflate''s own deflate', 'el deflate de libdeflate', 'o deflate da libdeflate', 'deflate от libdeflate'),
    // sHPng
    ('PNG images', 'imágenes PNG', 'imagens PNG', 'изображения PNG'),
    // sHPpa
    ('PNG, APNG, MNG, JNG through PPA: half the size of png, slow',
     'PNG, APNG, MNG y JNG con PPA: la mitad que png, lento',
     'PNG, APNG, MNG e JNG com o PPA: metade do png, lento',
     'PNG, APNG, MNG, JNG через PPA: вдвое меньше png, медленно'),
    // sHPja
    ('smallest (PJA)', 'el más chico (PJA)', 'o menor (PJA)', 'самый компактный (PJA)'),
    // sHBrunsli
    ('Google''s brunsli', 'brunsli de Google', 'brunsli do Google', 'brunsli от Google'),
    // sHZstd
    ('Zstandard', 'Zstandard', 'Zstandard', 'Zstandard'),
    // sHLz4
    ('LZ4 blocks', 'bloques LZ4', 'blocos LZ4', 'блоки LZ4'),
    // sHLz4hc
    ('LZ4 HC', 'LZ4 HC', 'LZ4 HC', 'LZ4 HC'),
    // sHLz4f
    ('LZ4 frames', 'tramas LZ4', 'quadros LZ4', 'кадры LZ4'),
    // sHUnity
    ('Unity bundles (UnityFS, LZ4 blocks)', 'paquetes de Unity (UnityFS, bloques LZ4)',
     'pacotes do Unity (UnityFS, blocos LZ4)', 'пакеты Unity (UnityFS, блоки LZ4)'),
    // sHLzma
    ('LZMA (.lzma, 7z data)', 'LZMA (.lzma, datos de 7z)', 'LZMA (.lzma, dados de 7z)', 'LZMA (.lzma, данные 7z)'),
    // sHLzip
    ('lzip', 'lzip', 'lzip', 'lzip'),
    // sHLzo1x
    ('LZO1X', 'LZO1X', 'LZO1X', 'LZO1X'),
    // sHLzo1c
    ('LZO1C', 'LZO1C', 'LZO1C', 'LZO1C'),
    // sHLzo2a
    ('LZO2A', 'LZO2A', 'LZO2A', 'LZO2A'),
    // sHFlac
    ('FLAC', 'FLAC', 'FLAC', 'FLAC'),
    // sHWavpack
    ('WavPack', 'WavPack', 'WavPack', 'WavPack'),
    // sHFsb
    ('FMOD sound banks (FSB5, Vorbis/ADPCM/PCM): slow, but not PCM',
     'bancos de sonido de FMOD (FSB5, Vorbis/ADPCM/PCM): lento, salvo PCM',
     'bancos de som do FMOD (FSB5, Vorbis/ADPCM/PCM): lento, exceto PCM',
     'звуковые банки FMOD (FSB5, Vorbis/ADPCM/PCM): медленно, кроме PCM'),
    // sHPmpa
    ('MP3, MP2 and MP1, with their tags, through PMPA',
     'MP3, MP2 y MP1, con sus etiquetas, con PMPA',
     'MP3, MP2 e MP1, com as suas etiquetas, com o PMPA',
     'MP3, MP2 и MP1 с тегами, через PMPA'),
    // sHPoa
    ('.flac and .ogg files, through POA: slow',
     'archivos .flac y .ogg, con POA: lento',
     'arquivos .flac e .ogg, com o POA: lento',
     'файлы .flac и .ogg, через POA: медленно'),
    // sNoLibrary
    (' (its library is not next to ytool)', ' (su biblioteca no está junto a ytool)',
     ' (a biblioteca dele não está junto ao ytool)', ' (его библиотеки нет рядом с ytool)'),
    // sRepeated
    ('Repeated data', 'Datos repetidos', 'Dados repetidos', 'Повторяющиеся данные'),
    // sDepthHint
    ('also look inside what it unpacks', 'buscar también dentro de lo que desempaqueta',
     'procurar também dentro do que desempacota', 'искать и внутри распакованного'),
    // sOther
    ('Other options', 'Otras opciones', 'Outras opções', 'Другие параметры'),
    // sOtherHint
    ('as on the command line (ytool help precomp)', 'como en la línea de comandos (ytool help precomp)',
     'como na linha de comando (ytool help precomp)', 'как в командной строке (ytool help precomp)'),
    // sUnIn
    ('.ytp file to unpack (or drop it on the window)', 'Archivo .ytp a desempaquetar (o arrástralo a la ventana)',
     'Arquivo .ytp para desempacotar (ou arraste-o para a janela)', 'Файл .ytp для распаковки (или перетащите в окно)'),
    // sUnOut
    ('Save the original as (or a folder)', 'Guardar el original como (o una carpeta)', 'Salvar o original como (ou uma pasta)', 'Сохранить оригинал как (или в папку)'),
    // sOptions
    (' Options ', ' Opciones ', ' Opções ', ' Параметры '),
    // sAnIn
    ('File or folder to analyze', 'Archivo o carpeta a analizar', 'Arquivo ou pasta para analisar', 'Файл или папка для анализа'),
    // sAnAbout
    ('Tries each codec on the file or folder, measures what it saves, and recommends a combination. ' +
     'The Pack page''s Detect button does the same and ticks the result for you.',
     'Prueba cada códec en el archivo o la carpeta, mide cuánto ahorra y recomienda una combinación. ' +
     'El botón Detectar de la página Empaquetar hace lo mismo y marca el resultado por ti.',
     'Testa cada codec no arquivo ou pasta, mede quanto economiza e recomenda uma combinação. ' +
     'O botão Detectar da página Empacotar faz o mesmo e marca o resultado para você.',
     'Пробует каждый кодек на файле или папке, измеряет экономию и рекомендует сочетание. ' +
     'Кнопка «Определить» на странице «Упаковать» делает то же самое и сама отмечает результат.'),
    // sCommand
    ('Command: ', 'Comando: ', 'Comando: ', 'Команда: '),
    // sCopy
    ('Copy', 'Copiar', 'Copiar', 'Копировать'),
    // sBtnPack
    ('Pack', 'Empaquetar', 'Empacotar', 'Упаковать'),
    // sBtnUnpack
    ('Unpack', 'Desempaquetar', 'Desempacotar', 'Распаковать'),
    // sBtnAnalyze
    ('Analyze', 'Analizar', 'Analisar', 'Анализировать'),
    // sBtnCancel
    ('Cancel', 'Cancelar', 'Cancelar', 'Отмена'),
    // sReady
    ('Ready.', 'Listo.', 'Pronto.', 'Готово к работе.'),
    // sPacking
    ('Packing...', 'Empaquetando...', 'Empacotando...', 'Упаковка...'),
    // sPackingOf  (%s of %s)
    ('Packing... %s of %s', 'Empaquetando... %s de %s', 'Empacotando... %s de %s', 'Упаковка... %s из %s'),
    // sUnpacking
    ('Unpacking...', 'Desempaquetando...', 'Desempacotando...', 'Распаковка...'),
    // sUnpackingOf (%s of %s)
    ('Unpacking... %s of %s', 'Desempaquetando... %s de %s', 'Desempacotando... %s de %s',
     'Распаковка... %s из %s'),
    // sTrying
    ('Trying each codec on the file...', 'Probando cada códec en el archivo...', 'Testando cada codec no arquivo...',
     'Пробую каждый кодек на файле...'),
    // sAnalyzing
    ('Analyzing...', 'Analizando...', 'Analisando...', 'Анализ...'),
    // sDone
    ('Done.', 'Hecho.', 'Concluído.', 'Готово.'),
    // sDoneSizes (name, before, after)
    ('Done: %s, %s -> %s.', 'Hecho: %s, %s -> %s.', 'Concluído: %s, %s -> %s.', 'Готово: %s, %s -> %s.'),
    // sSavedAs
    ('Saved as ', 'Guardado como ', 'Salvo como ', 'Сохранено как '),
    // sCancelled
    ('Cancelled.', 'Cancelado.', 'Cancelado.', 'Отменено.'),
    // sFailed (code)
    ('Failed (ytool exit code %d): see the messages below.', 'Falló (ytool salió con código %d): mira los mensajes de abajo.',
     'Falhou (ytool saiu com código %d): veja as mensagens abaixo.', 'Ошибка (код выхода ytool %d): см. сообщения ниже.'),
    // sTicked
    ('Ticked what helps this input (see below).', 'Marcado lo que sirve para esta entrada (mira abajo).',
     'Marcado o que ajuda nesta entrada (veja abaixo).', 'Отмечено то, что помогает этому вводу (см. ниже).'),
    // sNothingHelps
    ('No codec makes this input smaller: it has nothing ytool can unpack.',
     'Ningún códec achica esta entrada: no tiene nada que ytool pueda desempaquetar.',
     'Nenhum codec reduz esta entrada: ela não tem nada que o ytool possa desempacotar.',
     'Ни один кодек не уменьшает эти данные: в них нет ничего, что ytool может распаковать.'),
    // sChooseFirst
    ('Choose a file first.', 'Primero elige un archivo.', 'Primeiro escolha um arquivo.', 'Сначала выберите файл.'),
    // sTickOne
    ('Tick at least one codec, or press "Detect for this input".',
     'Marca al menos un códec, o presiona "Detectar para esta entrada".',
     'Marque pelo menos um codec, ou clique em "Detectar para esta entrada".',
     'Отметьте хотя бы один кодек или нажмите «Определить для этого ввода».'),
    // sDetectFile
    ('Detect needs a file or folder: choose one above.', 'Detectar necesita un archivo o una carpeta: elige uno arriba.',
     'Detectar precisa de um arquivo ou pasta: escolha um acima.', '«Определить» нужен файл или папка: выберите их выше.'),
    // sExists (path)
    ('%s already exists. Replace it?', '%s ya existe. ¿Reemplazarlo?', '%s já existe. Substituir?', '%s уже существует. Заменить?'),
    // sStillWorking
    ('ytool is still working. Stop it and close?', 'ytool todavía está trabajando. ¿Detenerlo y cerrar?',
     'O ytool ainda está trabalhando. Parar e fechar?', 'ytool ещё работает. Остановить и закрыть?'),
    // sNoYtool (path)
    ('ytool was not found next to this program (%s): put ytool-gui in ytool''s folder.',
     'No se encontró ytool junto a este programa (%s): pon ytool-gui en la carpeta de ytool.',
     'O ytool não foi encontrado junto a este programa (%s): coloque o ytool-gui na pasta do ytool.',
     'ytool не найден рядом с этой программой (%s): поместите ytool-gui в папку ytool.'),
    // sFilterYtp
    ('ytool files (*.ytp)|*.ytp|All files|*', 'Archivos de ytool (*.ytp)|*.ytp|Todos los archivos|*',
     'Arquivos do ytool (*.ytp)|*.ytp|Todos os arquivos|*', 'Файлы ytool (*.ytp)|*.ytp|Все файлы|*'),
    // sFilterAll
    ('All files|*', 'Todos los archivos|*', 'Todos os arquivos|*', 'Все файлы|*')
    ,
    // sTabTools
    ('  Tools  ', '  Herramientas  ', '  Ferramentas  ', '  Инструменты  '),
    // sWhatToDo
    ('What to do', 'Qué hacer', 'O que fazer', 'Что сделать'),
    // sActFind
    ('Find files inside a bigger one', 'Buscar archivos dentro de uno más grande',
     'Encontrar arquivos dentro de um maior', 'Найти файлы внутри большого'),
    // sActExtract
    ('Extract them (from a map)', 'Extraerlos (según un mapa)', 'Extraí-los (a partir de um mapa)',
     'Извлечь их (по карте)'),
    // sActErase
    ('Erase them', 'Borrarlos', 'Apagá-los', 'Стереть их'),
    // sActReplace
    ('Replace them with new versions', 'Reemplazarlos por versiones nuevas',
     'Substituí-los por versões novas', 'Заменить их новыми версиями'),
    // sActPutBack
    ('Put erased files back', 'Devolver archivos borrados', 'Devolver arquivos apagados',
     'Вернуть стёртые файлы'),
    // sDescFind
    ('Looks for each file of a folder inside a bigger file (an archive, a game''s data) and writes a map: ' +
     'which file is where. The big file is not changed.',
     'Busca cada archivo de una carpeta dentro de un archivo más grande (un paquete, los datos de un juego) ' +
     'y escribe un mapa: qué archivo está dónde. El archivo grande no se modifica.',
     'Procura cada arquivo de uma pasta dentro de um arquivo maior (um pacote, os dados de um jogo) ' +
     'e escreve um mapa: qual arquivo está onde. O arquivo grande não é alterado.',
     'Ищет каждый файл из папки внутри большого файла (архива, данных игры) и записывает карту: ' +
     'какой файл где находится. Большой файл не изменяется.'),
    // sDescExtract
    ('Copies out of the big file each piece a map (from Find or Erase) lists, one file per entry.',
     'Copia fuera del archivo grande cada parte que lista un mapa (de Buscar o Borrar), un archivo por entrada.',
     'Copia para fora do arquivo grande cada parte listada num mapa (de Encontrar ou Apagar), um arquivo por entrada.',
     'Копирует из большого файла каждый фрагмент из карты (от «Найти» или «Стереть»), по файлу на запись.'),
    // sDescErase
    ('Like Find, then fills each match with zeros. The size does not change. Keep the map: ' +
     '"Put erased files back" rebuilds the file from it.',
     'Como Buscar, y luego llena cada coincidencia con ceros. El tamaño no cambia. Guarda el mapa: ' +
     '"Devolver archivos borrados" reconstruye el archivo con él.',
     'Como Encontrar, e depois preenche cada ocorrência com zeros. O tamanho não muda. Guarde o mapa: ' +
     '"Devolver arquivos apagados" reconstrói o arquivo com ele.',
     'Как «Найти», затем заполняет каждое совпадение нулями. Размер не меняется. Сохраните карту: ' +
     '«Вернуть стёртые файлы» восстановит по ней файл.'),
    // sDescReplace
    ('Finds each file of the old folder inside the big file and writes over it the file with the same name ' +
     'from the new folder (up to the shorter of the two).',
     'Busca cada archivo de la carpeta vieja dentro del archivo grande y escribe encima el archivo del mismo ' +
     'nombre de la carpeta nueva (hasta el más corto de los dos).',
     'Procura cada arquivo da pasta antiga dentro do arquivo grande e escreve por cima o arquivo de mesmo ' +
     'nome da pasta nova (até o mais curto dos dois).',
     'Ищет каждый файл старой папки внутри большого файла и записывает поверх файл с тем же именем ' +
     'из новой папки (до длины более короткого).'),
    // sDescPutBack
    ('Writes the erased files back into the file, from the map Erase wrote and the folder of files.',
     'Vuelve a escribir los archivos borrados dentro del archivo, con el mapa que escribió Borrar y la carpeta de archivos.',
     'Escreve de volta os arquivos apagados dentro do arquivo, com o mapa que Apagar escreveu e a pasta de arquivos.',
     'Записывает стёртые файлы обратно в файл по карте от «Стереть» и папке с файлами.'),
    // sFStreams
    ('Folder with the files to look for', 'Carpeta con los archivos a buscar', 'Pasta com os arquivos a procurar',
     'Папка с файлами для поиска'),
    // sFOriginal
    ('Big file to look in', 'Archivo grande donde buscar', 'Arquivo grande onde procurar', 'Большой файл для поиска'),
    // sFMapOut
    ('Map to write (optional)', 'Mapa a escribir (opcional)', 'Mapa a escrever (opcional)', 'Записать карту (необязательно)'),
    // sFMapIn
    ('Map (from Find or Erase)', 'Mapa (de Buscar o Borrar)', 'Mapa (de Encontrar ou Apagar)', 'Карта (от «Найти» или «Стереть»)'),
    // sFOutFolder
    ('Folder to copy them to', 'Carpeta donde copiarlos', 'Pasta para onde copiá-los', 'Папка, куда их скопировать'),
    // sFOldFolder
    ('Folder with the old files', 'Carpeta con los archivos viejos', 'Pasta com os arquivos antigos', 'Папка со старыми файлами'),
    // sFNewFolder
    ('Folder with the new files (same names)', 'Carpeta con los archivos nuevos (mismos nombres)',
     'Pasta com os arquivos novos (mesmos nomes)', 'Папка с новыми файлами (те же имена)'),
    // sFTarget
    ('File to change', 'Archivo a modificar', 'Arquivo a alterar', 'Изменяемый файл'),
    // sKeepOriginal
    ('Keep the original: work on a copy (%s)', 'Conservar el original: trabajar en una copia (%s)',
     'Manter o original: trabalhar numa cópia (%s)', 'Сохранить оригинал: работать с копией (%s)'),
    // sInPlace
    ('This changes the file itself.', 'Esto modifica el archivo mismo.', 'Isto altera o próprio arquivo.',
     'Это изменяет сам файл.'),
    // sCopying
    ('Making the copy...', 'Haciendo la copia...', 'Fazendo a cópia...', 'Создание копии...'),
    // sBtnRun
    ('Run', 'Ejecutar', 'Executar', 'Выполнить'),
    // sWorking
    ('Working...', 'Trabajando...', 'Trabalhando...', 'Выполнение...'),
    // sFilterMap
    ('Maps (*.map)|*.map|All files|*', 'Mapas (*.map)|*.map|Todos los archivos|*',
     'Mapas (*.map)|*.map|Todos os arquivos|*', 'Карты (*.map)|*.map|Все файлы|*'),
    // sInShort
    ('Input', 'Entrada', 'Entrada', 'Вход'),
    // sOutShort
    ('Output', 'Salida', 'Saída', 'Выход'),
    // sSecCodecs
    ('Codecs (-m)', 'Códecs (-m)', 'Codecs (-m)', 'Кодеки (-m)'),
    // sMoreCodecs
    ('More (-m)', 'Más (-m)', 'Mais (-m)', 'Ещё (-m)'),
    // sMoreHint
    ('kraken, a plugin... joined with +', 'kraken, un plugin... unidos con +', 'kraken, um plugin... unidos com +', 'kraken, плагин... через +'),
    // sSecFinal
    ('Final compression', 'Compresión final', 'Compressão final', 'Финальное сжатие'),
    // sLevel
    ('Level', 'Nivel', 'Nível', 'Уровень'),
    // sHighX
    ('x: high compression', 'x: compresión alta', 'x: compressão alta', 'x: сильное сжатие'),
    // sDict
    ('Dictionary (:d)', 'Diccionario (:d)', 'Dicionário (:d)', 'Словарь (:d)'),
    // sOverlap
    ('Overlap (:o)', 'Solapamiento (:o)', 'Sobreposição (:o)', 'Перекрытие (:o)'),
    // sAuto
    ('auto', 'auto', 'auto', 'авто'),
    // sZsBy
    ('By (:ma)', 'Por (:ma)', 'Por (:ma)', 'Режим (:ma)'),
    // sZsLevels
    ('level', 'nivel', 'nível', 'уровень'),
    // sZsAlgo
    ('algorithm', 'algoritmo', 'algoritmo', 'алгоритм'),
    // sBlock
    ('Block (2^n MiB)', 'Bloque (2^n MiB)', 'Bloco (2^n MiB)', 'Блок (2^n МиБ)'),
    // sAlgo
    ('Algorithm', 'Algoritmo', 'Algoritmo', 'Алгоритм'),
    // sProgram
    ('Program', 'Programa', 'Programa', 'Программа'),
    // sProgHint
    ('the program and its options, as -e takes them', 'el programa y sus opciones, como los toma -e', 'o programa e suas opções, como -e os recebe', 'программа и её параметры, как для -e'),
    // sOff
    ('off', 'no', 'não', 'нет'),
    // sDdMem
    ('in memory (-dd)', 'en memoria (-dd)', 'na memória (-dd)', 'в памяти (-dd)'),
    // sMethod
    ('Method', 'Método', 'Método', 'Метод'),
    // sSrepParams
    ('Options for srep (-srep:…)', 'Opciones de srep (-srep:…)', 'Opções do srep (-srep:…)', 'Параметры srep (-srep:…)'),
    // sSrepHint
    ('joined with : (l512:a1)', 'unidas con : (l512:a1)', 'unidas com : (l512:a1)', 'через : (l512:a1)'),
    // sSeed
    ('Seed (-seed)', 'Semilla (-seed)', 'Semente (-seed)', 'Зерно (-seed)'),
    // sSeedHint
    ('64 hex digits: the same .ytp every time', '64 dígitos hex: el mismo .ytp siempre', '64 dígitos hex: o mesmo .ytp sempre', '64 hex-цифры: одинаковый .ytp'),
    // sOsrepParams
    ('OSREP options (-osrep:…)', 'Opciones de OSREP (-osrep:…)', 'Opções do OSREP (-osrep:…)', 'Параметры OSREP (-osrep:…)'),
    // sDedupMem
    ('Memory limit (-dm)', 'Límite de memoria (-dm)', 'Limite de memória (-dm)', 'Лимит памяти (-dm)'),
    // sFullScan
    ('full scan (-f)', 'búsqueda completa (-f)', 'busca completa (-f)', 'полный поиск (-f)'),
    // sSecAdv
    ('Advanced', 'Avanzadas', 'Avançadas', 'Дополнительно'),
    // sScanBlock
    ('Scan block (-c)', 'Bloque de búsqueda (-c)', 'Bloco de busca (-c)', 'Блок поиска (-c)'),
    // sLowMem
    ('Low memory (-lm)', 'Poca memoria (-lm)', 'Pouca memória (-lm)', 'Мало памяти (-lm)'),
    // sPriority
    ('Priority (-T)', 'Prioridad (-T)', 'Prioridade (-T)', 'Приоритет (-T)'),
    // sPrefetch
    ('Prefetch (-p)', 'Precarga (-p)', 'Pré-carga (-p)', 'Предзагрузка (-p)'),
    // sDecBlock
    ('Decode block (-db)', 'Bloque de decode (-db)', 'Bloco de decode (-db)', 'Блок декода (-db)'),
    // sOptimise
    ('optimise decode (-o)', 'optimizar decode (-o)', 'otimizar decode (-o)', 'ускорить декод (-o)'),
    // sPatchAll
    ('patch the rest (-pa)', 'parchear el resto (-pa)', 'corrigir o resto (-pa)', 'патчить остальное (-pa)'),
    // sVerbose
    ('verbose (-v)', 'detallado (-v)', 'detalhado (-v)', 'подробно (-v)'),
    // sPatchDiff
    ('As a patch (-df)', 'Como parche (-df)', 'Como patch (-df)', 'Как патч (-df)'),
    // sRule
    ('Codec a by b (-r)', 'Códec a con b (-r)', 'Codec a com b (-r)', 'Кодек a через b (-r)'),
    // sXDir
    ('Streams to (-x)', 'Streams a (-x)', 'Streams para (-x)', 'Потоки в (-x)'),
    // sXFail
    ('Failed ones to (-X)', 'Fallidos a (-X)', 'Falhos para (-X)', 'Неудачные в (-X)'),
    // sCfg
    ('Codec settings (-cfg)', 'Ajustes de códec (-cfg)', 'Ajustes de codec (-cfg)', 'Настройки кодека (-cfg)'),
    // sThreadsT
    ('Threads (-t)', 'Hilos (-t)', 'Threads (-t)', 'Потоки (-t)'),
    // sDepthD
    ('Depth (-d)', 'Profundidad (-d)', 'Profundidade (-d)', 'Глубина (-d)'),
    // sSplitC
    ('Parts of (-chunk)', 'Partes de (-chunk)', 'Partes de (-chunk)', 'Части по (-chunk)'),
    // sUnProg
    ('Packed with (-e)', 'Empaquetado con (-e)', 'Empacotado com (-e)', 'Упаковано с (-e)'),
    // sSecUnpack
    ('Unpacking', 'Desempaquetado', 'Desempacotamento', 'Распаковка'),
    // sSecTool
    ('Tool', 'Herramienta', 'Ferramenta', 'Инструмент'),
    // sSecReport
    ('Report', 'Informe', 'Relatório', 'Отчёт'),
    // sSecMem
    ('Memory and blocks', 'Memoria y bloques', 'Memória e blocos', 'Память и блоки'),
    // sStageWith (the final compressor, working at the same time)
    ('(+ %s)', '(+ %s)', '(+ %s)', '(+ %s)'),
    // sStageDedup (srep or OSREP)
    ('Removing repeated data with %s...', 'Quitando datos repetidos con %s...',
     'Removendo dados repetidos com %s...', 'Удаление повторов с %s...'),
    // sStageFinal (fast-lzma2, zpaq-std or the -e program)
    ('Finishing the final compression (%s)...', 'Terminando la compresión final (%s)...',
     'Terminando a compressão final (%s)...', 'Завершение сжатия (%s)...'),
    // sStagePrecomp
    ('Finding and unpacking streams', 'Buscando y desempaquetando streams',
     'Procurando e desempacotando streams', 'Поиск и распаковка потоков'),
    // sInstallTime
    ('Decode within', 'Descomprimir en', 'Descompactar em', 'Распаковать за'),
    // sInstallHint
    ('the most it may take on this PC: 90s, 2m, 1h', 'lo máximo que puede tardar en este PC: 90s, 2m, 1h',
     'o máximo que pode levar neste PC: 90s, 2m, 1h', 'не дольше, на этом ПК: 90s, 2m, 1h'),
    // sChooseOutput
    ('Choose where to save the result.', 'Elige dónde guardar el resultado.',
     'Escolha onde salvar o resultado.', 'Выберите, куда сохранить результат.'),
    // sNoCodec
    ('No codec is ticked ("Detect for this input" finds which ones help): the input will be compressed as it is. Continue?',
     'No hay ningún códec marcado ("Detectar para esta entrada" busca cuáles sirven): la entrada se comprimirá tal como está. ¿Continuar?',
     'Nenhum codec está marcado ("Detectar para esta entrada" encontra quais ajudam): a entrada será comprimida como está. Continuar?',
     'Не отмечен ни один кодек («Определить для этого ввода» находит полезные): данные будут сжаты как есть. Продолжить?'),
    // sSameFile (path)
    ('%s is one of the files this job reads: writing there would destroy it. Choose another name.',
     '%s es uno de los archivos que se leen: escribir ahí lo destruiría. Elige otro nombre.',
     '%s é um dos arquivos que são lidos: gravar ali o destruiria. Escolha outro nome.',
     '%s — один из читаемых файлов: запись туда уничтожит его. Выберите другое имя.'),
    // sInsideInput (path)
    ('%s is already there, inside the folder this job reads, and would be taken as part of it. Choose another name, or move it away first.',
     '%s ya existe, dentro de la carpeta que se lee, y se tomaría como parte de ella. Elige otro nombre, o muévelo antes.',
     '%s já existe, dentro da pasta que é lida, e seria tomado como parte dela. Escolha outro nome, ou mova-o antes.',
     '%s уже есть внутри читаемой папки и будет принят за её часть. Выберите другое имя или сначала переместите его.'),
    // sNotReplaced (what and why, where the result is)
    ('Finished, but could not replace %s. The result is in %s.',
     'Terminó, pero no se pudo reemplazar %s. El resultado está en %s.',
     'Terminou, mas não foi possível substituir %s. O resultado está em %s.',
     'Готово, но не удалось заменить %s. Результат находится в %s.'),
    // sMapLeft (path)
    ('The map of what was changed is in %s.', 'El mapa de lo que se cambió está en %s.',
     'O mapa do que foi alterado está em %s.', 'Карта изменений находится в %s.'),
    // sExistAll (several files)
    ('%s already exist. Replace them all?', '%s ya existen. ¿Reemplazarlos todos?',
     '%s já existem. Substituir todos?', '%s уже существуют. Заменить их все?')
  );

function L(S: TStr): string;
begin
  Result := Texts[S, Lang];
end;

function LangFromCode(const Code: string; Default: TLang): TLang;
var
  G: TLang;
begin
  Result := Default;
  for G := Low(TLang) to High(TLang) do
    if SameText(Copy(Code, 1, 2), LangCodes[G]) then
      exit(G);
end;

function SystemLang: TLang;
var
  Lg, Fb: string;
begin
  Lg := '';
  Fb := '';
  // LANG/LC_* on Unix, the user's UI language on Windows
  GetLanguageIDs(Lg, Fb);
  if Fb = '' then
    Fb := Lg;
  Result := LangFromCode(Fb, lgEn);
end;

end.
