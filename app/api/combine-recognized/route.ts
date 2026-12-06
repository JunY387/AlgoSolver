import { combineRecognized } from "../analysis";

export function POST(request: Request) {
  return combineRecognized(request);
}
