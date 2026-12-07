#!/usr/bin/env python3
"""Writes the synthetic InBody fixtures (synthetic/*.json) the parser's tests read.

Each file is what text recognition returns for a result sheet: one entry per
line, {"t": text, "l": left, "tp": top, "r": right, "b": bottom}, the box as
fractions of the image from the top left (`OcrLine.fromJson`), plus the
values the parser must read ("expect"). They are written to the 270, 570 and
770 sheets' layouts (label, value, normal range; the bar scales; the side
column), not copied from a real sheet: real photos' dumps go in ../photos/
(see ../README.md). Run it again after changing a layout:

    python3 test/fixtures/inbody/make_synthetic.py
"""
import json, os

here = os.path.dirname(os.path.abspath(__file__))
H = 0.012  # a line's height


def line(text, x, y, w=None, h=H):
    w = w if w is not None else 0.008 * len(text)
    return {'t': text, 'l': round(x, 4), 'tp': round(y, 4), 'r': round(x + w, 4), 'b': round(y + h, 4)}


def write(name, lines, expect, note):
    path = os.path.join(here, 'synthetic', name + '.json')
    with open(path, 'w', encoding='utf-8') as f:
        json.dump({'note': note, 'expect': expect, 'lines': lines}, f, indent=1, ensure_ascii=False)
        f.write('\n')


def inbody270(weight='72.6', smm='32.4', bfm='15.2', pbf='20.9', bmi='23.7', bmr='1610',
              score='78/100 Points', date='2024.03.15 18:22', drop=()):
    L = [
        line('InBody', 0.05, 0.03), line('InBody270', 0.80, 0.03),
        line('ID 0123', 0.05, 0.06), line('Height 175cm', 0.25, 0.06), line('Age 30', 0.45, 0.06),
        line('Gender Male', 0.58, 0.06), line('Test Date / Time', 0.72, 0.06),
        line('Body Composition Analysis', 0.05, 0.11),
        line('Total Body Water (L)', 0.05, 0.15), line('42.1', 0.35, 0.15), line('(37.4~45.8)', 0.42, 0.15),
        line('Protein (kg)', 0.05, 0.17), line('11.3', 0.35, 0.17), line('(10.0~12.2)', 0.42, 0.17),
        line('Minerals (kg)', 0.05, 0.19), line('3.95', 0.35, 0.19), line('(3.46~4.22)', 0.42, 0.19),
        line('Body Fat Mass (kg)', 0.05, 0.21), line(bfm, 0.35, 0.21), line('(8.9~17.8)', 0.42, 0.21),
        line('Weight (kg)', 0.05, 0.23), line(weight, 0.35, 0.23), line('(59.4~80.4)', 0.42, 0.23),
        line('Muscle-Fat Analysis', 0.05, 0.27),
        line('Under', 0.30, 0.29), line('Normal', 0.45, 0.29), line('Over', 0.65, 0.29),
        line('55 70 85 100 115 130 145 160 175 190 205 %', 0.30, 0.305, h=0.008),
        line('Weight (kg)', 0.05, 0.32), line(weight, 0.55, 0.321),
        line('70 80 90 100 110 120 130 140 150 160 170 %', 0.30, 0.337, h=0.008),
        line('SMM', 0.05, 0.35), line('Skeletal Muscle Mass (kg)', 0.05, 0.362, h=0.008),
        line(smm, 0.58, 0.351),
        line('40 60 80 100 160 220 280 340 400 460 520 %', 0.30, 0.372, h=0.008),
        line('Body Fat Mass (kg)', 0.05, 0.385), line(bfm, 0.50, 0.386),
        line('Obesity Analysis', 0.05, 0.42),
        line('BMI', 0.05, 0.44), line(bmi, 0.52, 0.441), line('Body Mass Index (kg/m²)', 0.05, 0.452, h=0.008),
        line('PBF', 0.05, 0.47), line(pbf, 0.54, 0.471), line('Percent Body Fat (%)', 0.05, 0.482, h=0.008),
        line('InBody Score', 0.75, 0.11), line(score, 0.75, 0.13),
        line('Weight Control', 0.75, 0.17), line('Target Weight 70.1 kg', 0.75, 0.19),
        line('Weight Control -2.5 kg', 0.75, 0.21), line('Fat Control -4.2 kg', 0.75, 0.23),
        line('Muscle Control +1.7 kg', 0.75, 0.25),
        line('Visceral Fat Level', 0.75, 0.30), line('Level 6', 0.75, 0.32), line('1 5 10 15 20', 0.75, 0.34),
        line('Research Parameters', 0.75, 0.40),
        line('Basal Metabolic Rate ' + bmr + ' kcal (1667~1949)', 0.75, 0.415),
        line('Fat Free Mass 57.4 kg (50.5~64.6)', 0.75, 0.44),
        line('Waist-Hip Ratio 0.88 (0.80~0.90)', 0.75, 0.458),
        line('Obesity Degree 108 % (90~110)', 0.75, 0.49),
    ]
    if date:
        L.append(line(date, 0.72, 0.075))
    return [l for l in L if l['t'] not in drop]


def inbody570(lb=False):
    u = 'lbs' if lb else 'kg'
    w, smm, bfm = ('179.2', '81.1', '37.3') if lb else ('81.3', '36.8', '16.9')
    height = 'Height 5ft. 11.0in.' if lb else 'Height 180cm'
    L = [
        line('InBody570', 0.05, 0.02), line('ID A-77', 0.05, 0.05), line(height, 0.22, 0.05),
        line('Age 34', 0.42, 0.05), line('Gender Male', 0.55, 0.05),
        line('Test Date / Time 12.10.2026 09:05', 0.68, 0.05),
        line('Body Composition Analysis', 0.05, 0.09),
        line('Intracellular Water (L)', 0.05, 0.12), line('27.3', 0.32, 0.12),
        line('Extracellular Water (L)', 0.05, 0.14), line('16.8', 0.32, 0.14),
        line('Dry Lean Mass (%s)' % u, 0.05, 0.16), line('44.8' if lb else '20.3', 0.32, 0.16),
        line('Body Fat Mass (%s)' % u, 0.05, 0.18), line(bfm, 0.32, 0.18),
        line('Total Body Water', 0.48, 0.12), line('44.1', 0.48, 0.135),
        line('Soft Lean Mass', 0.60, 0.12), line('60.5', 0.60, 0.135),
        line('Fat Free Mass', 0.70, 0.12), line('64.4', 0.70, 0.135),
        line('Weight', 0.82, 0.16), line(w, 0.82, 0.175), line('(66.2~89.6)', 0.90, 0.16),
        line('Muscle-Fat Analysis', 0.05, 0.25),
        line('55 70 85 100 115 130 145 160 175 190 205 %', 0.30, 0.285, h=0.008),
        line('Weight (%s)' % u, 0.05, 0.30), line(w, 0.58, 0.302),
        line('70 80 90 100 110 120 130 140 150 160 170 %', 0.30, 0.315, h=0.008),
        line('SMM (%s)' % u, 0.05, 0.33), line(smm, 0.60, 0.331),
        line('40 60 80 100 160 220 280 340 400 460 520 %', 0.30, 0.345, h=0.008),
        line('Body Fat Mass (%s)' % u, 0.05, 0.36), line(bfm, 0.48, 0.361),
        line('Obesity Analysis', 0.05, 0.40),
        line('BMI (kg/m²)', 0.05, 0.42), line('25.1', 0.55, 0.421),
        line('PBF (%)', 0.05, 0.45), line('20.8', 0.52, 0.451),
        line('Segmental Lean Analysis', 0.05, 0.50),
        line('Right Arm 3.85 kg 105.2%', 0.05, 0.52), line('Left Arm 3.79 kg 103.6%', 0.40, 0.52),
        line('Trunk 28.4 kg 101.0%', 0.22, 0.54),
        line('Segmental Fat Analysis', 0.55, 0.50), line('Right Arm 0.9 kg 98.1%', 0.55, 0.52),
        line('Visceral Fat Level', 0.05, 0.60), line('7', 0.40, 0.601), line('0 5 10 15 20', 0.25, 0.615, h=0.008),
        line('Research Parameters', 0.05, 0.64),
        line('Basal Metabolic Rate', 0.05, 0.66), line('1780 kcal', 0.40, 0.661),
        line('Obesity Degree', 0.05, 0.68), line('114 %', 0.40, 0.681),
        line('InBody Score', 0.75, 0.09), line('80 /100 Points', 0.75, 0.11),
        line('Body Composition History', 0.05, 0.75),
        line('Weight', 0.05, 0.77), line('82.0', 0.40, 0.771), line('80.9', 0.55, 0.771), line(w, 0.70, 0.771),
        line('10.08.26', 0.40, 0.79), line('11.09.26', 0.55, 0.79), line('12.10.26', 0.70, 0.79),
    ]
    return L


def inbody770():
    return [
        line('InBody 770', 0.05, 0.02),
        line('Height 165.0cm', 0.05, 0.05), line('Age 41', 0.25, 0.05), line('Gender Female', 0.40, 0.05),
        line('Test Date / Time 2026/09/30 07:45', 0.62, 0.05),
        line('Body Composition Analysis', 0.05, 0.09),
        line('Total Body Water 33.2 (29.6~36.2)', 0.05, 0.11),
        line('Protein 8.9 (7.9~9.7)', 0.05, 0.13),
        line('Minerals 3.12 (2.74~3.34)', 0.05, 0.15),
        line('Body Fat Mass 19.8 (13.3~21.3)', 0.05, 0.17),
        line('Weight 64.2 (47.1~63.7)', 0.05, 0.19),
        line('Muscle-Fat Analysis', 0.05, 0.23),
        line('Weight 64.2', 0.05, 0.25),
        line('Skeletal Muscle Mass 24.1 (22.4~27.4)', 0.05, 0.27),
        line('Body Fat Mass 19.8', 0.05, 0.29),
        line('Obesity Analysis', 0.05, 0.33),
        line('BMI 23.6 (18.5~25.0)', 0.05, 0.35),
        line('PBF 30.8 (18.0~28.0)', 0.05, 0.37),
        line('ECW/TBW 0.385', 0.05, 0.41),
        line('Segmental Body Water Analysis', 0.05, 0.45),
        line('InBody Score 72 /100 Points', 0.70, 0.09),
        line('Visceral Fat Area 98.4 cm²', 0.70, 0.30),
        line('Visceral Fat Level 9', 0.70, 0.32),
        line('Basal Metabolic Rate 1350 kcal (1301~1497)', 0.70, 0.36),
        line('Fat Free Mass 44.4 kg', 0.70, 0.38),
    ]


main270 = {'weight': 72.6, 'skeletalMuscle': 32.4, 'bodyFatMass': 15.2, 'bodyFat': 20.9, 'bmi': 23.7,
           'visceralFat': 6, 'bmr': 1610, 'inBodyScore': 78}
write('inbody270_kg', inbody270(),
      {'model': 'InBody270', 'date': '2024-03-15T18:22', 'heightCm': 175, 'values': main270, 'flagged': []},
      'InBody 270, kg: labels and values in columns, the bar scales between rows.')
write('inbody570_kg', inbody570(),
      {'model': 'InBody570', 'date': '2026-10-12T09:05', 'heightCm': 180,
       'values': {'weight': 81.3, 'skeletalMuscle': 36.8, 'bodyFatMass': 16.9, 'bodyFat': 20.8, 'bmi': 25.1,
                  'visceralFat': 7, 'bmr': 1780, 'inBodyScore': 80}, 'flagged': []},
      'InBody 570, kg: weight first in a box with its value below it, segmental and history tables.')
write('inbody570_lb', inbody570(lb=True),
      {'model': 'InBody570', 'date': '2026-10-12T09:05', 'heightCm': 180.3, 'inPounds': True,
       'values': {'weight': 81.3, 'skeletalMuscle': 36.8, 'bodyFatMass': 16.9, 'bodyFat': 20.8, 'bmi': 25.1,
                  'visceralFat': 7, 'bmr': 1780, 'inBodyScore': 80}, 'flagged': []},
      'InBody 570 printed in pounds (a US sheet): masses converted to kg.')
write('inbody770_kg', inbody770(),
      {'model': 'InBody770', 'date': '2026-09-30T07:45', 'heightCm': 165,
       'values': {'weight': 64.2, 'skeletalMuscle': 24.1, 'bodyFatMass': 19.8, 'bodyFat': 30.8, 'bmi': 23.6,
                  'visceralFat': 9, 'bmr': 1350, 'inBodyScore': 72}, 'flagged': []},
      'InBody 770: text recognition gave each label, value and range as one line.')
write('inbody270_misread', inbody270(weight='72,6', bfm='152', bmr='16l0', score='78/l00', date=None,
                                     drop=('SMM', 'Skeletal Muscle Mass (kg)')),
      {'model': 'InBody270', 'date': None, 'heightCm': 175,
       'values': {'weight': 72.6, 'skeletalMuscle': 32.4, 'bodyFatMass': 152, 'bodyFat': 20.9, 'bmi': 23.7, 'visceralFat': 6},
       'flagged': ['weight', 'bodyFatMass', 'bodyFat']},
      'A blurred 270: a comma decimal, a dropped decimal point, l for 1, no SMM label (its bar value is still found by its place) and no date.')
write('not_a_sheet', [
    line('CAIRO GYM', 0.3, 0.05), line('Membership 3 months', 0.1, 0.2),
    line('Total 2500.00 EGP', 0.1, 0.3), line('12/10/2026 18:00', 0.1, 0.4),
], {'model': None, 'date': '2026-10-12T18:00', 'heightCm': None, 'values': {}, 'flagged': []},
      'A gym receipt: no InBody value.')
print('written')
