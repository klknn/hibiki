module engine.playback_d_test;

import core.math : fabs, sin;
import engine.playback_mixer;

@nogc nothrow unittest {
  // 1. Test playhead advancement without looping
  double dt = 512.0 / 44100.0;
  double p1 = advancePlayhead(1.0, dt, false, 0.0, 0.0);
  assert(fabs(p1 - (1.0 + dt)) < 1e-9);

  // 2. Test playhead advancement with loop wrapping
  // When nextPos exceeds loopEnd (5.0s), wraps back relative to loopStart (1.0s)
  double p2 = advancePlayhead(4.99, 0.02, true, 1.0, 5.0);
  assert(fabs(p2 - 1.01) < 1e-6);

  // 2b. Test playhead advancement when seeking before loopStart (excess < 0)
  // Seeking to 0.5s with loop [2.0, 4.0] and advancing past 4.0s (e.g. step 3.6s -> 4.1s)
  // or when currentPos < loopStart and nextPos >= loopEnd: wrapped position must stay in [loopStart, loopEnd)
  double p2_neg = advancePlayhead(1.5, 2.6, true, 2.0, 4.0);
  assert(p2_neg >= 2.0 && p2_neg < 4.0);
  assert(fabs(p2_neg - 2.1) < 1e-6);

  // Also test when currentPos is before loopStart and we use negative time step or wrap from < loopStart
  double p2_before = advancePlayhead(0.5, 3.6, true, 2.0, 4.0);
  assert(p2_before >= 2.0 && p2_before < 4.0);
  assert(fabs(p2_before - 2.1) < 1e-6);

  // 3. Test applyTrackGainAndPan
  double[4] bufL = [1.0, -0.5, 0.25, 0.0];
  double[4] bufR = [0.5, 0.5, -0.5, 0.0];
  TrackMixStrip strip;
  strip.volume = 1.0f;
  strip.pan = -1.0f; // Hard left
  strip.audible = true;

  applyTrackGainAndPan(bufL[], bufR[], strip);
  // Hard left: Left = 1.0 * inL, Right = 0.0
  assert(fabs(bufL[0] - 1.0) < 1e-5);
  assert(fabs(bufR[0] - 0.0) < 1e-5);
  assert(fabs(strip.peakL - 1.0f) < 1e-5f);
  assert(fabs(strip.peakR - 0.0f) < 1e-5f);

  // Muted / silenced track
  bufL[] = 1.0;
  bufR[] = 1.0;
  strip.audible = false;
  applyTrackGainAndPan(bufL[], bufR[], strip);
  assert(bufL[0] == 0.0);
  assert(bufR[0] == 0.0);
  assert(strip.peakL == 0.0f);
  assert(strip.peakR == 0.0f);

  // 4. Test accumulateMix
  double[4] masterL = [0.1, 0.2, 0.3, 0.4];
  double[4] masterR = [0.1, 0.2, 0.3, 0.4];
  double[4] trkL = [0.5, 0.5, 0.5, 0.5];
  double[4] trkR = [0.2, 0.2, 0.2, 0.2];

  accumulateMix(trkL[], trkR[], masterL[], masterR[]);
  assert(fabs(masterL[0] - 0.6) < 1e-9);
  assert(fabs(masterR[0] - 0.3) < 1e-9);

  // 5. Test processMasterOutput
  float[8] interleaved;
  float peakL = 0.0f, peakR = 0.0f;
  processMasterOutput(masterL[], masterR[], interleaved[], peakL, peakR);

  assert(fabs(interleaved[0] - 0.6f) < 1e-6f);
  assert(fabs(interleaved[1] - 0.3f) < 1e-6f);
  assert(fabs(peakL - 0.9f) < 1e-6f);
  assert(fabs(peakR - 0.6f) < 1e-6f);

  // 6. Test renderAudioClipBlock (stereo + loop + fade-in/out)
  float[4] stereoClip = [0.5f, -0.5f, 1.0f, -1.0f];
  double[4] clipL = [0.0, 0.0, 0.0, 0.0];
  double[4] clipR = [0.0, 0.0, 0.0, 0.0];
  renderAudioClipBlock(stereoClip[], 2, true, 0, 0, 2, 0.0, 1.0, 0.0, 0.0,
      100.0, clipL[], clipR[]);
  assert(fabs(clipL[0] - 0.5) < 1e-6 && fabs(clipR[0] + 0.5) < 1e-6);
  assert(fabs(clipL[1] - 1.0) < 1e-6 && fabs(clipR[1] + 1.0) < 1e-6);
  assert(fabs(clipL[2] - 0.5) < 1e-6 && fabs(clipR[2] + 0.5) < 1e-6);
  assert(fabs(clipL[3] - 1.0) < 1e-6 && fabs(clipR[3] + 1.0) < 1e-6);

  // 7. Test renderAudioClipBlock mono with fade-in
  float[2] monoClip = [1.0f, 1.0f];
  double[2] monoL = [0.0, 0.0];
  double[2] monoR = [0.0, 0.0];
  renderAudioClipBlock(monoClip[], 1, false, 0, 0, 2, 0.0, 1.0, 1.0, 0.0, 100.0, monoL[],
      monoR[]);
  // At sample 0, t=0 => -30dB => ~0.03162; at sample 1, t=0.01 => slightly louder
  assert(monoL[0] > 0.03 && monoL[0] < 0.04);
  assert(monoL[1] > monoL[0]);
  assert(fabs(monoL[0] - monoR[0]) < 1e-9);

  // 8. Test accumulateAuxSend
  double[2] auxDstL = [0.1, 0.2];
  double[2] auxDstR = [0.3, 0.4];
  double[2] auxSrcL = [1.0, 2.0];
  double[2] auxSrcR = [0.5, 1.0];
  accumulateAuxSend(auxSrcL[], auxSrcR[], auxDstL[], auxDstR[], 0.5f);
  assert(fabs(auxDstL[0] - 0.6) < 1e-9);
  assert(fabs(auxDstL[1] - 1.2) < 1e-9);
  assert(fabs(auxDstR[0] - 0.55) < 1e-9);
  assert(fabs(auxDstR[1] - 0.9) < 1e-9);

  // 9. Test renderAudioClipBlock with trimSamples > 0 and startSample < trimSamples
  float[4] trimmedClip = [0.1f, 0.2f, 0.3f, 0.4f];
  double[2] trimL = [0.0, 0.0];
  double[2] trimR = [0.0, 0.0];
  renderAudioClipBlock(trimmedClip[], 1, true, 2, 1, 2, 0.0, 1.0, 0.0, 0.0,
      100.0, trimL[], trimR[]);
  // startSample=1 wraps positively into [2, 4) -> 3 (0.4f), then sample 2 -> 2 (0.3f)
  assert(fabs(trimL[0] - 0.4) < 1e-6);
  assert(fabs(trimL[1] - 0.3) < 1e-6);

  // 10. Test renderSessionAudioClipBlock (stereo looping & mono non-looping)
  float[4] sessStereo = [0.2f, -0.2f, 0.8f, -0.8f];
  double[4] sessL = [0.0, 0.0, 0.0, 0.0];
  double[4] sessR = [0.0, 0.0, 0.0, 0.0];
  renderSessionAudioClipBlock(sessStereo[], 2, true, 1, sessL[], sessR[]);
  assert(fabs(sessL[0] - 0.8) < 1e-6 && fabs(sessR[0] + 0.8) < 1e-6);
  assert(fabs(sessL[1] - 0.2) < 1e-6 && fabs(sessR[1] + 0.2) < 1e-6);
  assert(fabs(sessL[2] - 0.8) < 1e-6 && fabs(sessR[2] + 0.8) < 1e-6);

  // 11. Test computeWaveformSummary
  float[8] recBuf = [0.1f, 0.0f, -0.9f, 0.0f, 0.3f, 0.0f, -0.4f, 0.0f];
  float[2] summary;
  computeWaveformSummary(recBuf[], 2, summary[]);
  assert(fabs(summary[0] - 0.9f) < 1e-6f);
  assert(fabs(summary[1] - 0.4f) < 1e-6f);

  // 12. Test d_double_to_float_stereo / d_float_to_double_stereo
  double[2] srcDblL = [0.25, -0.75];
  double[2] srcDblR = [-0.5, 0.5];
  float[2] tmpFltL;
  float[2] tmpFltR;
  d_double_to_float_stereo(srcDblL.ptr, srcDblR.ptr, tmpFltL.ptr, tmpFltR.ptr, 2);
  assert(fabs(tmpFltL[0] - 0.25f) < 1e-6f && fabs(tmpFltL[1] + 0.75f) < 1e-6f);
  assert(fabs(tmpFltR[0] + 0.5f) < 1e-6f && fabs(tmpFltR[1] - 0.5f) < 1e-6f);

  double[2] dstDblL;
  double[2] dstDblR;
  d_float_to_double_stereo(tmpFltL.ptr, tmpFltR.ptr, dstDblL.ptr, dstDblR.ptr, 2);
  assert(fabs(dstDblL[0] - 0.25) < 1e-6 && fabs(dstDblL[1] + 0.75) < 1e-6);
  assert(fabs(dstDblR[0] + 0.5) < 1e-6 && fabs(dstDblR[1] - 0.5) < 1e-6);

  // 13. Test applyTrackEq (0.5 flat passthrough, 1.0 low-shelf boost on 50Hz, 0.0 cut, bell/high boost)
  enum double TWO_PI = 6.28318530717958647692;
  double[24] eqState = 0.0;
  double[512] flatL = void;
  double[512] flatR = void;
  foreach (i; 0 .. 512) {
    double v = 0.25 * sin(TWO_PI * 50.0 * i / 44100.0);
    flatL[i] = v;
    flatR[i] = v;
  }
  applyTrackEq(flatL[], flatR[], 44100.0, 0.5f, 0.5f, 0.5f, eqState.ptr);
  assert(fabs(flatL[100] - 0.25 * sin(TWO_PI * 50.0 * 100 / 44100.0)) < 1e-9);

  eqState[] = 0.0;
  double[512] lowBoostL = void;
  double[512] lowBoostR = void;
  double[512] lowCutL = void;
  double[512] lowCutR = void;
  foreach (i; 0 .. 512) {
    double v = 0.25 * sin(TWO_PI * 50.0 * i / 44100.0);
    lowBoostL[i] = v;
    lowBoostR[i] = v;
    lowCutL[i] = v;
    lowCutR[i] = v;
  }
  applyTrackEq(lowBoostL[], lowBoostR[], 44100.0, 1.0f, 0.5f, 0.5f, eqState.ptr);
  double[24] eqStateCut = 0.0;
  applyTrackEq(lowCutL[], lowCutR[], 44100.0, 0.0f, 0.5f, 0.5f, eqStateCut.ptr);
  double rmsBoost = 0.0;
  double rmsCut = 0.0;
  foreach (i; 256 .. 512) {
    rmsBoost += lowBoostL[i] * lowBoostL[i];
    rmsCut += lowCutL[i] * lowCutL[i];
  }
  assert(rmsBoost > rmsCut * 4.0);

  // 14. Test applyStereoSeparation (-1.0 mono merge, 0.0 passthrough, +1.0 wide)
  double[2] sepL = [1.0, 0.8];
  double[2] sepR = [-1.0, 0.0];
  applyStereoSeparation(sepL[], sepR[], 0.0f);
  assert(fabs(sepL[0] - 1.0) < 1e-9 && fabs(sepR[0] + 1.0) < 1e-9);
  applyStereoSeparation(sepL[], sepR[], -1.0f);
  assert(fabs(sepL[0] - sepR[0]) < 1e-9 && fabs(sepL[1] - sepR[1]) < 1e-9);
  assert(fabs(sepL[1] - 0.4) < 1e-9);

  double[2] wideL = [0.6, 0.6];
  double[2] wideR = [0.2, 0.2];
  applyStereoSeparation(wideL[], wideR[], 1.0f);
  // Mid=0.4, Side=0.2; scaled by (1 + 1.0)=2 -> Mid +/- 2*Side => 0.8 and 0.0
  assert(fabs(wideL[0] - 0.8) < 1e-9 && fabs(wideR[0] - 0.0) < 1e-9);

  // 15. Test blendDryWet (0.0 dry, 0.5 midpoint, 1.0 wet)
  double[2] dryL = [1.0, 0.0];
  double[2] dryR = [0.5, -0.5];
  double[2] wetL = [0.0, 1.0];
  double[2] wetR = [-0.5, 0.5];
  blendDryWet(dryL[], dryR[], wetL[], wetR[], 0.5f);
  assert(fabs(wetL[0] - 0.5) < 1e-9 && fabs(wetR[1] - 0.0) < 1e-9);
  blendDryWet(dryL[], dryR[], wetL[], wetR[], 0.0f);
  assert(fabs(wetL[0] - 1.0) < 1e-9 && fabs(wetR[0] - 0.5) < 1e-9);

  // 16. Test applyTrackEqCached matches applyTrackEq bit-identically across blocks
  double[24] refState = 0.0;
  double[48] cachedState = 0.0;
  double[512] refL = void;
  double[512] refR = void;
  double[512] cL = void;
  double[512] cR = void;
  foreach (blk; 0 .. 3) {
    foreach (i; 0 .. 512) {
      const double v = 0.2 * sin(TWO_PI * 220.0 * (blk * 512 + i) / 44100.0);
      refL[i] = v;
      refR[i] = -v;
      cL[i] = v;
      cR[i] = -v;
    }
    applyTrackEq(refL[], refR[], 44100.0, 0.8f, 0.3f, 0.7f, refState.ptr);
    applyTrackEqCached(cL[], cR[], 44100.0, 0.8f, 0.3f, 0.7f, cachedState.ptr);
    foreach (i; 0 .. 512) {
      assert(fabs(refL[i] - cL[i]) < 1e-12);
      assert(fabs(refR[i] - cR[i]) < 1e-12);
    }
  }
}
