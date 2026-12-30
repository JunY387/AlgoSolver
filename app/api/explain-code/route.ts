import { explainCode } from "../analysis";

export function POST(request: Request) {
  return explainCode(request);
}
