let isChinese = false;

export function setLanguage(chinese: boolean) {
  isChinese = chinese;
}

/** Messages that the caller of `foo ai` sees, in the language of Foo. */
export const text = (english: string, chinese: string) => (isChinese ? chinese : english);
