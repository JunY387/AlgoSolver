export const tabColumns = 4;
export const maxIndentLevels = 3;

export function leadingIndent(line: string) {
  let columns = 0;
  let length = 0;
  while (length < line.length) {
    const char = line[length];
    if (char === " ") columns++;
    else if (char === "\t") columns += tabColumns - columns % tabColumns;
    else break;
    length++;
  }
  return { length, columns };
}
