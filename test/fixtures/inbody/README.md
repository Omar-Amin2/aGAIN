# InBody sheet fixtures

`test/services/inbody_sheet_parser_test.dart` runs `InBodySheetParser` on every `.json` file in
`synthetic/` and `photos/`. Each file is what on-device text recognition returned for one result
sheet, and what the parser must read from it:

```json
{
  "note": "where the sheet came from",
  "expect": {
    "model": "InBody270", "date": "2024-03-15T18:22", "heightCm": 175, "inPounds": false,
    "values": {"weight": 72.6, "skeletalMuscle": 32.4, "bodyFatMass": 15.2, "bodyFat": 20.9,
               "bmi": 23.7, "visceralFat": 6, "bmr": 1610, "inBodyScore": 78},
    "flagged": []
  },
  "lines": [{"t": "Weight (kg)", "l": 0.05, "tp": 0.23, "r": 0.14, "b": 0.242}]
}
```

`values` lists only what the parser must find. A value that the photo doesn't show clearly is left
out, so the test also checks that the parser doesn't invent it.

- **`synthetic/`** is written by `make_synthetic.py` to the 270, 570 and 770 layouts. None of it
  comes from a real sheet.
- **`photos/`** holds dumps of real photos. In a debug build, the scan's check screen has
  **Copy text-recognition dump** (in the ⋯ menu), which copies the JSON above with `expect` filled
  from the values as saved. Paste it into `photos/<model>_<n>.json`, fix `expect` to what the
  sheet really says, and remove the person's name and ID from the lines. Keep the photo itself
  out of the repo.

## Photos needed

`photos/inbody230_1.json` and `_2` are the first real sheet (an InBody 230, 7 Dec; one photo
recognised at two sizes). Each of these becomes a fixture too, and the parser is tuned until all
of them pass:

| # | Sheet | Photo |
|---|---|---|
| 1–3 | InBody 270 (the commonest in Egyptian gyms) | flat on a table, daylight, whole sheet in frame |
| 4–5 | InBody 270 | held in the hand, slightly curled, indoor light |
| 6 | InBody 270 | at an angle (about 20°), glare from overhead lights |
| 7–8 | InBody 570 | flat, whole sheet |
| 9 | InBody 570 | cropped: only the top half (Body Composition and Muscle-Fat) |
| 10–11 | InBody 770 | flat, whole sheet |
| 12 | InBody 770 or 570 | printed in pounds (a US or Gulf gym), if one can be found |
| 13 | Any model | a photocopy or a faded thermal print |
| 14 | Any model | a gym's Arabic-localised sheet, if one exists |
| 15 | Any model | the screen of the InBody machine, or the LookinBody app's result page |
| 16+ | Any model | more of whatever the gyms around you print (aim for 15–30 in all) |

For each photo, also write down the true values from the sheet (or keep the sheet), so `expect`
is right. Sheets with a different name or ID cost nothing extra: the name is removed from the
fixture.
