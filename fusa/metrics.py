# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 WiSilicon. All rights reserved.
"""metrics.py -- ISO 26262-5 硬體架構指標：故障分類、SPFM／LFM／PMHF（第一階）與抽樣信賴界限。

供 P2（SPFM）、P3（LFM）的統計式故障注入使用；本模組只做計算，不跑模擬。

門檻（ISO 26262-5:2018 表 4、表 5、表 6；ASIL A 與 QM 沒有規定）：
            SPFM    LFM    PMHF
  ASIL B   ≥ 90%   ≥ 60%   < 100 FIT（10⁻⁷/h）
  ASIL C   ≥ 97%   ≥ 80%   < 100 FIT
  ASIL D   ≥ 99%   ≥ 90%   < 10 FIT（10⁻⁸/h）

故障分類（每個注入結果歸入一類）：
  S      safe：無告警、功能正確、結束時 main/shadow 狀態一致（故障沒有影響）
  SPF    single-point：分區沒有任何安全機制涵蓋，且故障違反安全目標
  RF     residual：分區有安全機制涵蓋，但這個故障未被偵測且違反安全目標
  MPF_D  multiple-point detected：被安全機制偵測（dcls_err_o 告警）
  MPF_L  multiple-point latent：安全機制本身的故障，未被偵測也未被察覺，留下潛伏狀態
注入結果 → 分類，依分區角色（fault_model.yaml 的 role）：
                        detected   safe   residual            latent（狀態不一致、尚未失效）
  function（受涵蓋）     MPF_D      S      RF                  RF（保守；延長執行可再判定）
  function（無涵蓋）     —          S      SPF                 SPF（保守）
  safety_mechanism      MPF_D      S      RF（不應發生，標記）  MPF_L

公式（λ 為故障率，可用 FIT 或相對權重；Σ 對所有安全相關分區）：
  SPFM = 1 − Σ(λ_SPF + λ_RF) / Σλ
  LFM  = 1 − Σλ_MPF_L / Σ(λ − λ_SPF − λ_RF)        分母為 0 時無定義（回傳 None）
  PMHF（第一階）≈ Σ(λ_SPF + λ_RF)  [FIT]           未含雙點故障項，需提供每位元 FIT 才計算
分區內各類 λ = λ_分區 × 該類在樣本中的比例。保守值：λ_SPF+λ_RF 與 λ_MPF_L 的比例改用
Clopper-Pearson 單側上界（預設 95%），得到 SPFM／LFM 的保守下限。
"""
import math

ASIL_ORDER = ['QM', 'A', 'B', 'C', 'D']
ISO_TARGETS = {
    'QM': None, 'A': None,
    'B': {'spfm': 0.90, 'lfm': 0.60, 'pmhf_fit': 100.0},
    'C': {'spfm': 0.97, 'lfm': 0.80, 'pmhf_fit': 100.0},
    'D': {'spfm': 0.99, 'lfm': 0.90, 'pmhf_fit': 10.0},
}
CLASSES = ('S', 'SPF', 'RF', 'MPF_D', 'MPF_L')
OUTCOMES = ('detected', 'recovered', 'safe', 'masked', 'residual', 'silent', 'latent')


def classify(role, outcome, covered=True):
    """回傳 (類別, 註記)。outcome 使用 FI 活動的結果名稱（masked=safe、silent=residual、recovered=detected）。"""
    o = {'masked': 'safe', 'silent': 'residual', 'recovered': 'detected'}.get(outcome, outcome)
    if o not in ('detected', 'safe', 'residual', 'latent'):
        raise ValueError('未知的注入結果 %r' % outcome)
    if o == 'safe':
        return 'S', ''
    if role == 'function':
        if not covered:
            return ('SPF', '保守：潛伏狀態視為違反安全目標') if o == 'latent' else (
                ('SPF', '') if o == 'residual' else ('MPF_D', '無涵蓋分區卻告警，請檢查分區設定'))
        if o == 'detected':
            return 'MPF_D', ''
        return ('RF', '保守：潛伏狀態視為違反安全目標') if o == 'latent' else ('RF', '')
    if role == 'safety_mechanism':
        if o == 'detected':
            return 'MPF_D', ''
        if o == 'latent':
            return 'MPF_L', ''
        return 'RF', '安全機制故障直接造成功能失效，不應發生，需分析'
    raise ValueError('未知的分區角色 %r' % role)


def _log_binom_cdf(k, n, p):
    """log P(X ≤ k)，X ~ Bin(n, p)。"""
    if p <= 0:
        return 0.0
    if p >= 1:
        return 0.0 if k >= n else -math.inf
    terms = [math.lgamma(n + 1) - math.lgamma(i + 1) - math.lgamma(n - i + 1) + i * math.log(p) + (n - i) * math.log1p(-p)
             for i in range(k + 1)]
    m = max(terms)
    return m + math.log(sum(math.exp(t - m) for t in terms))


def cp_upper(k, n, conf=0.95):
    """Clopper-Pearson 單側上界：P(X ≤ k; n, p_u) = 1 − conf。n=0 回傳 1。"""
    if n == 0:
        return 1.0
    if k >= n:
        return 1.0
    alpha, lo, hi = math.log(1 - conf), k / n, 1.0
    for _ in range(200):
        mid = (lo + hi) / 2
        if _log_binom_cdf(k, n, mid) > alpha:
            lo = mid
        else:
            hi = mid
    return hi


def metrics(partitions, conf=0.95, fit_per_bit=None):
    """partitions：[{name, role, covered, bits, safety_related, counts:{類別:次數}}]。

    λ_分區 = bits × fit_per_bit（未提供時以 bits 為相對權重，PMHF 回傳 None）。
    回傳 dict：每分區明細、SPFM／LFM（點估計與保守下限）、PMHF（第一階，FIT）。
    """
    rows, tot, tot_c = [], {c: 0.0 for c in CLASSES}, {'bad': 0.0, 'lat': 0.0}
    lam_all = 0.0
    for p in partitions:
        if not p.get('safety_related', True):
            continue
        n = sum(p['counts'].get(c, 0) for c in CLASSES)
        if n == 0:
            raise ValueError('分區 %s 沒有樣本' % p['name'])
        lam = p['bits'] * (fit_per_bit if fit_per_bit else 1.0)
        frac = {c: p['counts'].get(c, 0) / n for c in CLASSES}
        k_bad = p['counts'].get('SPF', 0) + p['counts'].get('RF', 0)
        k_lat = p['counts'].get('MPF_L', 0)
        u_bad, u_lat = cp_upper(k_bad, n, conf), cp_upper(k_lat, n, conf)
        for c in CLASSES:
            tot[c] += lam * frac[c]
        tot_c['bad'] += lam * u_bad
        tot_c['lat'] += lam * min(u_lat, 1 - k_bad / n)
        lam_all += lam
        cov = p['counts'].get('MPF_D', 0)
        rows.append(dict(name=p['name'], role=p['role'], n=n, lam=lam, fractions=frac,
                         dc=(cov / (cov + k_bad)) if (cov + k_bad) else None,
                         bad_upper=u_bad, latent_upper=u_lat))
    if lam_all == 0:
        raise ValueError('沒有安全相關分區')
    bad = tot['SPF'] + tot['RF']
    spfm = 1 - bad / lam_all
    lfm_den = lam_all - bad
    lfm = (1 - tot['MPF_L'] / lfm_den) if lfm_den > 0 else None
    spfm_lo = 1 - tot_c['bad'] / lam_all
    lfm_den_c = lam_all - tot_c['bad']
    lfm_lo = (1 - tot_c['lat'] / lfm_den_c) if lfm_den_c > 0 else None
    return dict(partitions=rows, lambda_total=lam_all, lambda_by_class=tot, spfm=spfm, spfm_lower=spfm_lo,
                lfm=lfm, lfm_lower=lfm_lo, conf=conf,
                pmhf_fit=bad if fit_per_bit else None,
                pmhf_note='第一階估算 Σ(λ_SPF+λ_RF)，未含雙點故障項' if fit_per_bit else '未提供 fit_per_bit，不計算 PMHF')


def judge(result, asil):
    """依 ISO_TARGETS 比對保守下限；ASIL A／QM 無門檻回傳 NOT_APPLICABLE。"""
    t = ISO_TARGETS.get(asil)
    if t is None:
        return {'status': 'NOT_APPLICABLE', 'reason': 'ISO 26262-5 對 ASIL %s 沒有指標門檻' % asil}
    checks = {'spfm': result['spfm_lower'] >= t['spfm'],
              'lfm': result['lfm_lower'] is None or result['lfm_lower'] >= t['lfm']}
    if result['pmhf_fit'] is not None:
        checks['pmhf'] = result['pmhf_fit'] < t['pmhf_fit']
    return {'status': 'PASS' if all(checks.values()) else 'FAIL', 'checks': checks, 'targets': t}
