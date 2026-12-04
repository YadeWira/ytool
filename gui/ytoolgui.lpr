program ytoolgui;

{ ytool-gui (0.9.9g): a window over the ytool program next to it. It runs
  ytool as a separate process (with -bar, whose PROGRESS lines it reads), so
  the engine is the same one the command line uses, a job can be cancelled
  without harm, and the window never freezes. Built with Lazarus' LCL:
  native on Windows (win32 widgets) and Linux (GTK2). See gui/README.md. }

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, GuiTheme, GuiMain;

// Windows: the manifest for themed controls (common controls 6) and DPI
// awareness (ytool-gui.manifest; ytool-gui-win.res is made from it with
// fpcres, see contrib/build-gui.sh)
{$IFDEF WINDOWS}
{$R ytool-gui-win.res}
{$ENDIF}

begin
  RequireDerivedFormResource := False;
  Application.Title := 'ytool';
  Application.Scaled := True;
  Application.Initialize;
  // the black theme and the font, before any window is made
  ThemeStart;
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
end.
