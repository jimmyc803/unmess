# Unmess

Sorts the loose files on your Mac's Desktop, Downloads and Documents. One button puts them back.

1. Open Terminal (press Cmd-Space, type "Terminal", press Return).
2. Paste this and press Return:

```
curl -fsSL https://raw.githubusercontent.com/jimmyc803/unmess/main/unmess | perl
```

3. A page opens in your browser. Tick the folders and file types you want cleaned up, then press **Sort**.

If macOS asks whether Terminal can access your folders, allow it. To undo later, paste the same line and press **Put back**.

- Files go into a `Sorted` folder inside the folder they were already in.
- Folders, code and unfinished downloads stay put.
- Your files are never deleted, overwritten or uploaded.
- **Put back** undoes the last sort, even after you quit. Press it again to undo the one before.

Nothing to install or remove. It uses only what comes with macOS.

## Changing it

File types and folder names are at the top of `unmess`. Run the tests with `perl test.pl`. To try it on another folder, use `perl unmess --root some/folder`, where that folder contains its own `Desktop`, `Downloads` or `Documents`.
