const tokenPattern = /"""|'''|\.\.\.|(?:\*\*|\/\/|<<|>>)=?|[+\-*/%@&|^=!<>:]=|->|[\p{ID_Start}_][\p{ID_Continue}]*|[0-9]+|[ \t]+|./gu;

const symbols = new Map(Object.entries({
  "(": "左圆括号", ")": "右圆括号", "[": "左方括号", "]": "右方括号",
  "{": "左大括号", "}": "右大括号", ",": "逗号", ":": "冒号", ";": "分号",
  ".": "点", "...": "三个点", "=": "等号", "+": "加号", "-": "减号",
  "*": "星号", "/": "斜杠", "%": "百分号", "<": "小于号", ">": "大于号",
  "!": "感叹号", "?": "问号", "&": "与号", "|": "竖线", "^": "脱字符",
  "~": "波浪号", "@": "艾特符号", "#": "井号", "\\": "反斜杠", "'": "单引号", '"': "双引号",
  "'''": "三个单引号", '"""': "三个双引号", "`": "反引号", "==": "两个等号",
  "<=": "小于等于号", ">=": "大于等于号", "**": "两个星号", "//": "两条斜杠",
  "<<": "两个小于号", ">>": "两个大于号", "->": "右箭头",
}));

const digits = "零一二三四五六七八九";

function speakNumber(value: number): string {
  if (value < 10) return digits[value];
  if (value >= 1000) return Array.from(String(value), digit => digits[Number(digit)]).join("");
  if (value >= 100) {
    const remainder = value % 100;
    const hundreds = `${digits[Math.floor(value / 100)]}百`;
    if (!remainder) return hundreds;
    if (remainder < 10) return `${hundreds}零${digits[remainder]}`;
    return `${hundreds}${remainder < 20 ? "一" : ""}${speakNumber(remainder)}`;
  }
  const tens = Math.floor(value / 10);
  const ones = value % 10;
  return `${tens === 1 ? "" : digits[tens]}十${ones ? digits[ones] : ""}`;
}

function speakCount(value: number) {
  return value === 2 ? "两" : speakNumber(value);
}

function speakWhitespace(whitespace: string) {
  return (whitespace.match(/ +|\t+/g) ?? []).map(group =>
    `${speakCount(group.length)}个${group[0] === "\t" ? "制表符" : "空格"}`);
}

function speakToken(token: string) {
  const symbol = symbols.get(token);
  if (symbol) return symbol;

  const punctuation = Array.from(token, character => symbols.get(character));
  if (punctuation.every(Boolean)) return punctuation.join("，");

  return (token.match(/_+|[^_]+/g) ?? []).map(part => {
    if (part.startsWith("_")) {
      return part.length === 1 ? "下划线" : `${speakCount(part.length)}条下划线`;
    }
    const capitals = (part.match(/\p{Lu}/gu) ?? []).map(letter => `${letter} 大写`);
    return [part, ...capitals].join("，");
  }).join("，");
}

export function codeLines(code: string): string[] {
  const lines = code.replace(/\r\n?/g, "\n").split("\n");
  if (lines[lines.length - 1] === "") lines.pop();
  return lines;
}

export function formatSpokenCode(code: string): string[] {
  const lines = codeLines(code);
  let multilineQuote = "";

  return lines.map((line, index) => {
    const prefix = `第${speakNumber(index + 1)}行`;
    if (!line.trim() && !multilineQuote) return `${prefix}，空行。`;

    let quote = multilineQuote;
    let comment = false;
    let escaped = false;
    const indentation = quote ? "" : line.match(/^[ \t]*/)?.[0] ?? "";
    const narration = indentation ? [`缩进${speakWhitespace(indentation).join("，")}`] : [];

    for (const token of line.slice(indentation.length).match(tokenPattern) ?? []) {
      if (/^[ \t]+$/.test(token)) {
        if (quote) narration.push(...speakWhitespace(token));
      } else {
        narration.push(speakToken(token));
        if (!comment && !escaped) {
          if (token === quote) quote = "";
          else if (!quote && token === "#") comment = true;
          else if (!quote && /^(?:'|"|'''|""")$/.test(token)) quote = token;
        }
      }
      escaped = !!quote && !escaped && token === "\\";
    }

    multilineQuote = quote.length === 3 || escaped ? quote : "";
    return `${prefix}，${narration.length ? narration.join("，") : "空行"}。`;
  });
}
