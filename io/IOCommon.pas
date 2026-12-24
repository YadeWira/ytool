unit IOCommon;

interface

uses
  SysUtils, Classes, StrUtils, Types, Math,
  Generics.Defaults, Generics.Collections;

const
  YTOOL_IODEC = $314C5458;
  YTOOL_EXEC = $324C5458;
  YTOOL_MAPSUF1 = '-tmp';
  YTOOL_MAPSUF2 = '_mapped.io';
  YTOOL_MAPSUF3 = '.tmp';

type
  PEntryStruct1 = ^TEntryStruct1;

  TEntryStruct1 = packed record
    Filename: String[255];
    Position: Int64;
    Size: Integer;
  end;

  TEntryStructComparer = class(TComparer<TEntryStruct1>)
  public
    function Compare({$IF FPC_FULLVERSION >= 30204}const{$ELSE}constref{$ENDIF} Left, Right: TEntryStruct1): Integer; override;
  end;

  TPatchOp = (opNone, opDelete, opMissing, opDifferent);

  PEntryStruct2 = ^TEntryStruct2;

  TEntryStruct2 = packed record
    Op: TPatchOp;
    Filename: String[255];
    Size: Int64;
  end;

var
  EntryStructCmp: TEntryStructComparer;

implementation

function TEntryStructComparer.Compare({$IF FPC_FULLVERSION >= 30204}const{$ELSE}constref{$ENDIF} Left, Right: TEntryStruct1)
  : Integer;
begin
  Result := Integer(CompareValue(Left.Position, Right.Position));
end;

initialization

EntryStructCmp := TEntryStructComparer.Create;

end.
