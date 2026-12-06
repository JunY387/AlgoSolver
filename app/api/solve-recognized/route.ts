import { solveRecognized } from "../analysis";

export function POST(request: Request) {
  return solveRecognized(request);
}
