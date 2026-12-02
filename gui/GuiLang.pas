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
    sWhatInside, sDetect, sDetectHint,
    sGrpDeflate, sGrpJpeg, sGrpZstd, sGrpLzma, sGrpLzo, sGrpWav,
    sHZlib, sHPreflate, sHLibdeflate, sHPng, sHPja, sHBrunsli, sHZstd, sHLz4,
    sHLz4hc, sHLz4f, sHLzma, sHLzip, sHLzo1x, sHLzo1c, sHLzo2a, sHFlac, sHWavpack,
    sNoLibrary,
    sResult, sCompressResult, sRepeated,
    sLvOff, sLvFast, sLvNormal, sLvGood, sLvStrong, sLvMax,
    sDdOff, sDdStreams, sDdOsrep,
    sAdvanced, sThreads, sThreadsAuto, sDepth, sDepthHint, sOther, sOtherHint,
    sUnIn, sUnOut, sOptions, sUnThreadsAuto,
    sAnIn, sAnAbout,
    sCommand, sCopy, sBtnPack, sBtnUnpack, sBtnAnalyze, sBtnCancel,
    sReady, sPacking, sPackingOf, sUnpacking, sUnpackingOf, sTrying, sAnalyzing,
    sDone, sDoneSizes, sSavedAs, sCancelled, sFailed, sTicked, sNothingHelps,
    sChooseFirst, sTickOne, sDetectFile, sExists, sStillWorking, sNoYtool,
    sFilterYtp, sFilterAll,
    sTabTools, sWhatToDo, sActFind, sActExtract, sActErase, sActReplace, sActPutBack,
    sDescFind, sDescExtract, sDescErase, sDescReplace, sDescPutBack,
    sFStreams, sFOriginal, sFMapOut, sFMapIn, sFOutFolder, sFOldFolder, sFNewFolder,
    sFTarget, sKeepOriginal, sInPlace, sCopying, sBtnRun, sWorking, sFilterMap,
    sLvZsp, sSplit, sSplitHint);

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
    // sWhatInside
    (' What to look for inside ', ' Qué buscar adentro ', ' O que procurar dentro ', ' Что искать внутри '),
    // sDetect
    ('Detect for this file', 'Detectar para este archivo', 'Detectar para este arquivo', 'Определить для этого файла'),
    // sDetectHint
    ('tries every codec on the file and ticks the ones that help',
     'prueba cada códec en el archivo y marca los que sirven',
     'testa cada codec no arquivo e marca os que ajudam',
     'пробует каждый кодек на файле и отмечает полезные'),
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
    ('WAV audio', 'Audio WAV', 'Áudio WAV', 'Аудио WAV'),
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
    // sNoLibrary
    (' (its library is not next to ytool)', ' (su biblioteca no está junto a ytool)',
     ' (a biblioteca dele não está junto ao ytool)', ' (его библиотеки нет рядом с ytool)'),
    // sResult
    (' Result ', ' Resultado ', ' Resultado ', ' Результат '),
    // sCompressResult
    ('Compress the result', 'Comprimir el resultado', 'Comprimir o resultado', 'Сжать результат'),
    // sRepeated
    ('Repeated data', 'Datos repetidos', 'Dados repetidos', 'Повторяющиеся данные'),
    // sLvOff
    ('Off - leave the .ytp for another compressor (7-Zip, zpaq...)',
     'No - dejar el .ytp para otro compresor (7-Zip, zpaq...)',
     'Não - deixar o .ytp para outro compressor (7-Zip, zpaq...)',
     'Нет - оставить .ytp для другого архиватора (7-Zip, zpaq...)'),
    // sLvFast
    ('Fast (-l1)', 'Rápido (-l1)', 'Rápido (-l1)', 'Быстро (-l1)'),
    // sLvNormal
    ('Normal (-l3)', 'Normal (-l3)', 'Normal (-l3)', 'Обычно (-l3)'),
    // sLvGood
    ('Good (-l5)', 'Bueno (-l5)', 'Bom (-l5)', 'Хорошо (-l5)'),
    // sLvStrong
    ('Strong (-l7)', 'Fuerte (-l7)', 'Forte (-l7)', 'Сильно (-l7)'),
    // sLvMax
    ('Maximum (-l9)', 'Máximo (-l9)', 'Máximo (-l9)', 'Максимум (-l9)'),
    // sDdOff
    ('Off', 'No', 'Não', 'Нет'),
    // sDdStreams
    ('Store repeated streams once (-dd)', 'Guardar una vez los streams repetidos (-dd)',
     'Guardar uma vez os streams repetidos (-dd)', 'Хранить повторяющиеся потоки один раз (-dd)'),
    // sDdOsrep
    ('Also repeated data, with OSREP (-ddo)', 'También los datos repetidos, con OSREP (-ddo)',
     'Também os dados repetidos, com OSREP (-ddo)', 'Также повторяющиеся данные, с OSREP (-ddo)'),
    // sAdvanced
    ('Advanced options', 'Opciones avanzadas', 'Opções avançadas', 'Дополнительные параметры'),
    // sThreads
    ('Threads', 'Hilos', 'Threads', 'Потоки'),
    // sThreadsAuto
    ('Automatic (half the CPUs)', 'Automático (la mitad de los CPU)', 'Automático (metade das CPUs)',
     'Автоматически (половина процессоров)'),
    // sDepth
    ('Depth', 'Profundidad', 'Profundidade', 'Глубина'),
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
    ('Save the original as', 'Guardar el original como', 'Salvar o original como', 'Сохранить оригинал как'),
    // sOptions
    (' Options ', ' Opciones ', ' Opções ', ' Параметры '),
    // sUnThreadsAuto
    ('Threads: automatic', 'Hilos: automático', 'Threads: automático', 'Потоки: автоматически'),
    // sAnIn
    ('File to analyze', 'Archivo a analizar', 'Arquivo para analisar', 'Файл для анализа'),
    // sAnAbout
    ('Tries each codec on the file, measures what it saves, and recommends a combination. ' +
     'The Pack page''s Detect button does the same and ticks the result for you.',
     'Prueba cada códec en el archivo, mide cuánto ahorra y recomienda una combinación. ' +
     'El botón Detectar de la página Empaquetar hace lo mismo y marca el resultado por ti.',
     'Testa cada codec no arquivo, mede quanto economiza e recomenda uma combinação. ' +
     'O botão Detectar da página Empacotar faz o mesmo e marca o resultado para você.',
     'Пробует каждый кодек на файле, измеряет экономию и рекомендует сочетание. ' +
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
    // sUnpackingOf (stream %s of %s)
    ('Unpacking... stream %s of %s', 'Desempaquetando... stream %s de %s', 'Desempacotando... stream %s de %s',
     'Распаковка... поток %s из %s'),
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
    ('Ticked what helps this file (see below).', 'Marcado lo que sirve para este archivo (mira abajo).',
     'Marcado o que ajuda neste arquivo (veja abaixo).', 'Отмечено то, что помогает этому файлу (см. ниже).'),
    // sNothingHelps
    ('No codec makes this file smaller: it has nothing ytool can unpack.',
     'Ningún códec achica este archivo: no tiene nada que ytool pueda desempaquetar.',
     'Nenhum codec reduz este arquivo: ele não tem nada que o ytool possa desempacotar.',
     'Ни один кодек не уменьшает этот файл: в нём нет ничего, что ytool может распаковать.'),
    // sChooseFirst
    ('Choose a file first.', 'Primero elige un archivo.', 'Primeiro escolha um arquivo.', 'Сначала выберите файл.'),
    // sTickOne
    ('Tick at least one codec, or press "Detect for this file".',
     'Marca al menos un códec, o presiona "Detectar para este archivo".',
     'Marque pelo menos um codec, ou clique em "Detectar para este arquivo".',
     'Отметьте хотя бы один кодек или нажмите «Определить для этого файла».'),
    // sDetectFile
    ('Detect works on a file: choose one above.', 'Detectar funciona con un archivo: elige uno arriba.',
     'Detectar funciona com um arquivo: escolha um acima.', '«Определить» работает с файлом: выберите его выше.'),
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
    // sLvZsp (level, level)
    ('zpaq-std, level %d (-zsp%d)', 'zpaq-std, nivel %d (-zsp%d)', 'zpaq-std, nível %d (-zsp%d)',
     'zpaq-std, уровень %d (-zsp%d)'),
    // sSplit
    ('Split into parts of', 'Partir en partes de', 'Dividir em partes de', 'Разбить на части по'),
    // sSplitHint
    ('as 700mb or 4gb; empty: one file', 'como 700mb o 4gb; vacío: un solo archivo',
     'como 700mb ou 4gb; vazio: um só arquivo', 'например 700mb или 4gb; пусто: один файл')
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
