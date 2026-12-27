@echo off
rem Ship recipe, stage 5: the paint bake. The faction's paint (tools\blender\kits\FACTION\paint.py) and the shape reference's surface
rem grime are baked to texture atlases (hull: albedo, ORM, detail normal; parts: albedo, ORM) on the 5080, then the ship is rendered
rem at the concept camera (studio light and concept light) and at the fixed views. About 30 to 40 minutes.
rem The bake script is the ship json's "bake" (env.bat; default bakeAb6.py, which builds whichever hull module the json names).
rem Stops with FAILED (non-zero exit) when the bake or a render writes nothing.
rem Issue 592: "bake": "none" in the ship json means this ship has no paint stack yet. The stage then bakes nothing: stage 4's
rem build goes on as the stage 5 ship, unpainted, and stage 7 exports it as an unbaked test export (said so in its files).
rem Issue 601: "bake": "stack" paints a ship built from a build sheet with its faction kit's paint stack (env.bat turns it into
rem bake_sheet.py: masks baked from the ship's own geometry, procedural layers, the faction's trim sheet and decals, colours
rem sampled from the concept, never the concept projected). A faction with no stack yet goes the "none" way, said so below.
call "%~dp0env.bat"
if defined R209_PAINT_VARIANT (
  "%BPY%" -B "%RC%\paint_guard.py" bake "%JOB%" "%CELL%" "%BAKE%"
  if errorlevel 1 goto bad
)
if not defined R209_PAINT_ROOT goto inputs_ready
if not exist "%JOB%\concept.png" (
  set "TMO_STEP=private paint concept input"
  call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%BPY%" "%RC%\ship.py" %SHIP% concept "%JOB%\concept.png"
  if errorlevel 1 goto bad
)
if not exist "%JOB%\concept.png" goto bad
rem Keep any earlier fitted camera as an input, never change the ordinary recipe folder.
if exist "%V%\recipe\%SHIP%\concept_camera.json" copy /y "%V%\recipe\%SHIP%\concept_camera.json" "%JOB%\concept_camera.json" > nul
:inputs_ready
if not defined SHEET if not exist "%B0%" (echo Stage 5 FAILED: no shape reference at %B0%. Run stage 2 first. & goto bad)
if /i not "%BAKE%"=="none" goto bake
if not exist "%JOB%\build\%CELL%.blend" (echo Stage 5 FAILED: no stage 4 build at %JOB%\build\%CELL%.blend. Run stage 4 first. & goto bad)
copy /y "%JOB%\build\%CELL%.blend" "%JOB%\%CELL%.blend" > nul
if not "%STACK_NOTE%"=="" echo Stage 5: %STACK_NOTE%
echo Stage 5: no paint stack for this ship yet ^(bake none^): the unpainted stage 4 build goes on.
goto baked
:bake
rem Issue 2431: before the bake, this ship's faction stack's glow surfaces pass (only its own kit, Artoo on PR 2432) the surface check's own rule and every slit zone the
rem Hullbreaker kit builds is a stack zone (seconds; the PC pilot of C14s_23 failed only after its whole bake without it).
set "TMO_STEP=recipe 5 stack cover selftest"
if /i "%BAKE%"=="bake_sheet.py" call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%B%" -b --python-exit-code 1 -P "%RC%\stack_cover_selftest.py" -- %FACTION% > "%JOB%\log_stack_cover.txt" 2>&1
if /i "%BAKE%"=="bake_sheet.py" if not "%ERRORLEVEL%"=="0" (findstr /b /c:"FAIL" "%JOB%\log_stack_cover.txt" & echo Stage 5 FAILED: a paint stack surface would read as unpainted. See %JOB%\log_stack_cover.txt & goto bad)
rem R555 (issue 3095): 4096 is the default bake size, not a cap. A ship json's "bake_res" bakes larger; the size is printed.
set BAKE_RES=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get bake_res"`) do set BAKE_RES=%%L
if not defined BAKE_RES set BAKE_RES=4096
echo Stage 5: baking at %BAKE_RES% px
rem Issue 3095 follow-up: with no GPU job-count ceiling the declared VRAM need is the guard, so a bake above 4096 declares
rem 4 GiB per 4096 squared (8192 = 16, capped at 14 on the 16 GB card) unless the caller already set PC_GPU_VRAM_GB.
set "BAKE_OLD_VRAM=%PC_GPU_VRAM_GB%"
set /a BAKE_RES_N=BAKE_RES 2>nul
rem Round once at the end (Artoo on PR 3109): in units of 64 px, 4 GiB at 64x64 units is 4096 px; ceil(4*R*R/4096).
set /a BAKE_RES_U=(BAKE_RES_N+63)/64
set /a BAKE_VRAM=(4*BAKE_RES_U*BAKE_RES_U+4095)/4096
if %BAKE_VRAM% GTR 14 set BAKE_VRAM=14
if not defined PC_GPU_VRAM_GB if %BAKE_RES_N% GTR 4096 set "PC_GPU_VRAM_GB=%BAKE_VRAM%"
set "TMO_STEP=recipe 5 paint bake"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_BAKE_CAP% "%B%" -b --python-exit-code 1 -P "%R%\%BAKE%" -- "%JOB%" "%B0%" none %CELL% %BAKE_RES% 64 > "%JOB%\log_bake.txt" 2>&1
set "BAKE_ERR=%ERRORLEVEL%"
set "PC_GPU_VRAM_GB=%BAKE_OLD_VRAM%"
if not "%BAKE_ERR%"=="0" (echo Stage 5 FAILED: the bake ^(%BAKE%^) exited code %BAKE_ERR%. See %JOB%\log_bake.txt & goto bad)
rem Issue 726: Cycles can fail shader compilation while Blender still exits zero and writes the completion marker.
findstr /i /c:"out of SVM stack space" /c:"failed to compile" /c:"shader compilation failed" /c:"shader compilation error" /c:"shader compile error" /c:"error compiling" "%JOB%\log_bake.txt" > nul
if not errorlevel 1 (echo Stage 5 FAILED: Cycles could not compile a bake shader. See %JOB%\log_bake.txt & goto bad)
findstr /L /c:"[209] %CELL% {" "%JOB%\log_bake.txt" > nul || (echo Stage 5 FAILED: the bake ^(%BAKE%^) wrote nothing. See %JOB%\log_bake.txt & goto bad)
rem issue 601: every surface seen from outside carries the stack: no inside room colour and no unpainted surface in six views
set "TMO_STEP=recipe 5 surface check"
if /i "%BAKE%"=="bake_sheet.py" call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%B%" -b --python-exit-code 1 "%JOB%\%CELL%.blend" -P "%RC%\surface_check.py" -- "%JOB%\surface" > "%JOB%\log_surface.txt" 2>&1
if /i "%BAKE%"=="bake_sheet.py" if not "%ERRORLEVEL%"=="0" (echo Stage 5 FAILED: the surface check exited code %ERRORLEVEL%. See %JOB%\log_surface.txt & goto bad)
if /i "%BAKE%"=="bake_sheet.py" (findstr /b /c:"PASS surface check" "%JOB%\log_surface.txt" || (findstr /c:"surface check" /c:"seen from outside" "%JOB%\log_surface.txt" & echo Stage 5 FAILED: surfaces seen from outside without the paint stack. See %JOB%\log_surface.txt & goto bad))
rem Issue 1291, issue 1517: the surface-detail check, for every ship of every faction (Ryan, Nov 19: C13's flesh "looks like red
rem clay"; Nov 21, Navy O2 and O3 offered at normal relief 1.5 against 3.5: "make sure the level of detail is on both so they
rem don't look like clay"). The relief in the normal map, the colour's local contrast and the roughness spread are measured over
rem the outside skin's texels against the faction's floors. A FAIL fails the stage; only a dated opt-out from Ryan in the ship
rem json passes a ship under its floor (tools/recipe/detail_check.py). Its one verdict line must be in log_detail.txt: the pick
rem and publish sheets (offer_sheet.py) and the publish (publish_ship.py) refuse a job without a PASS or OPT-OUT line there.
set "TMO_STEP=recipe 5 detail check"
if /i not "%BAKE%"=="bake_sheet.py" (
  echo detail check NOT RUN: bake %BAKE% is not the paint stack, so this ship cannot be offered or published> "%JOB%\log_detail.txt"
  type "%JOB%\log_detail.txt"
  goto detail_done
)
call "%REPO%\tools\pc\tmo.bat" %RECIPE_CHECK_CAP% "%B%" -b --python-exit-code 1 "%JOB%\%CELL%.blend" -P "%RC%\detail_check.py" -- "%JOB%" %CELL% "%R209_SHIP%" > "%JOB%\log_detail.txt" 2>&1
set "DETAIL_ERR=%ERRORLEVEL%"
if "%DETAIL_ERR%"=="0" goto detail_pass
rem Pilot review only (R547, issue 3124). Keep the FAIL verdict so the offer and publish tools refuse the ship.
rem A watchdog failure or a check that could not measure must still stop the stage.
if not "%DETAIL_ERR%"=="1" goto detail_failed
if not "%RECIPE_DETAIL_PILOT%"=="1" goto detail_failed
findstr /b /l /c:"MEASURED FLOOR MISS:" "%JOB%\log_detail.txt" > nul || goto detail_failed
findstr /b /l /c:"detail check FAIL: a flat clay surface" "%JOB%\log_detail.txt" || goto detail_failed
echo Stage 5: measured floor miss kept for pilot review ^(RECIPE_DETAIL_PILOT=1^): this ship cannot be offered or published
goto detail_done
:detail_failed
findstr /c:"detail check" "%JOB%\log_detail.txt"
echo Stage 5 FAILED: the surface-detail check failed. See %JOB%\log_detail.txt
goto bad
:detail_pass
findstr /b /c:"PASS detail check" /c:"OPT-OUT detail check" "%JOB%\log_detail.txt" || (echo Stage 5 FAILED: the surface-detail check wrote no PASS line. See %JOB%\log_detail.txt & goto bad)
:detail_done
if not "%R209_BENT_NORMAL%"=="1" goto bent_done
setlocal
set "PC_GPU_MODE=none"
set "TMO_STEP=recipe 5 bent normals"
set "TMO_EXPECT=%JOB%\%CODE%_bent_normal.png;%JOB%\%CODE%_bent_normal_report.json"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_BAKE_CAP% "%B%" -b --python-exit-code 1 -P "%RC%\bent_normal_bake.py" -- --input "%JOB%\%CELL%.blend" --out "%JOB%" --code "%CODE%" --device CPU > "%JOB%\log_bent_normal.txt" 2>&1
if not "%ERRORLEVEL%"=="0" (echo Stage 5 FAILED: bent normal bake. See %JOB%\log_bent_normal.txt & goto bad)
endlocal
:bent_done
if /i "%BAKE%"=="bake_sheet.py" if exist "%JOB%\density.json" "%BPY%" -c "import json,sys;d=json.load(open(sys.argv[1]))['summary'];print('Stage 5 R224 density (reported, not a pass bar): paint flags',len(d['paint_flags']),'mesh flags',len(d['mesh_flags']));[print('  ',f) for f in d['paint_flags']+d['mesh_flags']]" "%JOB%\density.json"
:baked
rem the ship's own fitted concept camera (stage 3), so the concept side still belongs to this ship and not to C15s_23
set CAMJ=
for /f "usebackq delims=" %%L in (`""%BPY%" "%RC%\ship.py" %SHIP% get concept_camera"`) do set CAMJ=%%L
if not "%CAMJ%"=="" set CAMJ=%REPO%\%CAMJ%
if "%CAMJ%"=="" if exist "%JOB%\concept_camera.json" set CAMJ=%JOB%\concept_camera.json
set CAMARG=
if not "%CAMJ%"=="" set CAMARG=--cam=%CAMJ%
rem Sheet ships have authored seams, not the legacy four-piece break preview's mandatory longitudinal cut.
set PAINTVIEWS=
if not "%SHEET%"=="" set PAINTVIEWS=--views=concept,hero,side,top,below,battle
rem Issue 873: one log per render pass, and every pass is checked on its own exit code and on its own RENDER DONE line.
rem A failed or silent second or third pass can no longer hide behind the first pass's line.
set "TMO_STEP=recipe 5 studio renders"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_RENDER_CAP% "%B%" -b --python-exit-code 1 "%JOB%\%CELL%.blend" -P "%R%\render.py" -- "%JOB%\r" %CELL% "%CAMARG%" %PAINTVIEWS% > "%JOB%\log_render.txt" 2>&1
if not "%ERRORLEVEL%"=="0" (echo Stage 5 FAILED: render pass 1 ^(default views^) exited code %ERRORLEVEL%. See %JOB%\log_render.txt & goto bad)
findstr /L /c:"RENDER DONE" "%JOB%\log_render.txt" > nul || (echo Stage 5 FAILED: render pass 1 ^(default views^) wrote no RENDER DONE. See %JOB%\log_render.txt & goto bad)
set "TMO_STEP=recipe 5 concept render"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_RENDER_CAP% "%B%" -b --python-exit-code 1 "%JOB%\%CELL%.blend" -P "%R%\render.py" -- "%JOB%\r" %CELL% --views=concept --light=concept "%CAMARG%" > "%JOB%\log_render_concept.txt" 2>&1
if not "%ERRORLEVEL%"=="0" (echo Stage 5 FAILED: render pass 2 ^(concept light^) exited code %ERRORLEVEL%. See %JOB%\log_render_concept.txt & goto bad)
findstr /L /c:"RENDER DONE" "%JOB%\log_render_concept.txt" > nul || (echo Stage 5 FAILED: render pass 2 ^(concept light^) wrote no RENDER DONE. See %JOB%\log_render_concept.txt & goto bad)
rem Issue 363: the far side still, so paint is judged away from the concept camera too (R160 point (f)). The underside is a
rem default view; the starboard side (the side the concept camera does not see) is on request only in render.py.
set "TMO_STEP=recipe 5 far-side renders"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_RENDER_CAP% "%B%" -b --python-exit-code 1 "%JOB%\%CELL%.blend" -P "%R%\render.py" -- "%JOB%\r" %CELL% --views=side_s,hero_s > "%JOB%\log_render_far.txt" 2>&1
if not "%ERRORLEVEL%"=="0" (echo Stage 5 FAILED: render pass 3 ^(far side^) exited code %ERRORLEVEL%. See %JOB%\log_render_far.txt & goto bad)
findstr /L /c:"RENDER DONE" "%JOB%\log_render_far.txt" > nul || (echo Stage 5 FAILED: render pass 3 ^(far side^) wrote no RENDER DONE. See %JOB%\log_render_far.txt & goto bad)
if defined SHEET goto skip_close
set "TMO_STEP=recipe 5 close-up renders"
call "%REPO%\tools\pc\tmo.bat" %RECIPE_RENDER_CAP% "%B%" -b --python-exit-code 1 "%JOB%\%CELL%.blend" -P "%R%\close6.py" -- "%JOB%\close" %CELL% > "%JOB%\log_close.txt" 2>&1
if not "%ERRORLEVEL%"=="0" (echo Stage 5 FAILED: the close-ups exited code %ERRORLEVEL%. See %JOB%\log_close.txt & goto bad)
goto close_done
:skip_close
echo Stage 5: skipped C15s close-ups for sheet ship %SHIP%. > "%JOB%\log_close.txt"
type "%JOB%\log_close.txt"
:close_done
rem Issue 363: the blink sheet, and the standing checks for paint sides, texture licences and light sizes.
"%BPY%" "%RC%\blink.py" "%JOB%\concept.png" "%JOB%\r\%CELL%_concept_cl.png" "%JOB%\bow_blink.gif" > "%JOB%\log_blink.txt" 2>&1
if errorlevel 1 (type "%JOB%\log_blink.txt" & echo Stage 5 FAILED: the blink sheet was not written. See %JOB%\log_blink.txt & goto bad)
type "%JOB%\log_blink.txt"
for %%C in (paint licences lights) do (
  "%BPY%" "%RC%\standing.py" %%C --ship "%R209_SHIP%" --job "%JOB%" > "%JOB%\log_standing_%%C.txt" 2>&1
  if errorlevel 1 (type "%JOB%\log_standing_%%C.txt" & echo Stage 5 FAILED: the standing %%C check did not pass. See %JOB%\log_standing_%%C.txt & goto bad)
  type "%JOB%\log_standing_%%C.txt"
)
if defined SHEET (echo Stage 5 done: renders in %JOB%\r) else (echo Stage 5 done: renders in %JOB%\r and %JOB%\close)
if "%RECIPE_NOPAUSE%"=="" pause
exit /b 0
:bad
if "%RECIPE_NOPAUSE%"=="" pause
exit /b 1
