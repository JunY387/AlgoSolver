// Shared by the offline conversation replay and the opt-in effort comparison.
struct CodingCase {
    let id: String
    let question: String
    let context: [(Voice,String)]

    // Coding follow-ups that only make sense with the earlier conversation: the interviewer
    // changes a requirement or builds on code we discussed. Graded by hidden tests.
    static let all: [CodingCase] = [
        CodingCase(id:"X1", question:"Now the limit and the window should come from the constructor, RateLimiter(limit, window), and a rejected request must not count against the client. Can you write the full class?", context:[
            (.other,"Let's build a rate limiter for our public API. Write a class RateLimiter with allow(client_id, now) that allows at most three requests per client in any ten-second sliding window. now is a timestamp in seconds."),
            (.mine,"I'd keep a deque of timestamps per client and drop the ones older than ten seconds before checking the count."),
            (.other,"Good.")]),
        CodingCase(id:"X2", question:"Two changes. Ignore lines with a 5xx status, and paths can have query strings like /api/users?id=3, which should count as /api/users. Break ties alphabetically. Show me the updated top_endpoints.", context:[
            (.other,"We have access logs. Each line looks like 2026-12-01T10:00:03Z GET /api/users 200 123ms. Write top_endpoints(lines, k) that returns the k most requested paths as a list."),
            (.mine,"I'd split each line on spaces, take the third field as the path and count them with a Counter."),
            (.other,"Okay.")]),
        CodingCase(id:"X3", question:"Now intervals that only touch, like [1, 2] and [2, 3], should stay separate. And instead of merging a whole list, you get a list that is already merged and sorted plus one new interval. Write insert(intervals, new) that returns the merged list.", context:[
            (.other,"Write merge(intervals) that merges overlapping intervals."),
            (.mine,"I'd sort by start, then extend the last interval whenever the next one overlaps it."),
            (.other,"Looks right. Let me change the problem a bit.")]),
        CodingCase(id:"X4", question:"Add a time to live. The constructor becomes TTLCache(capacity, ttl), and put(key, value, now) and get(key, now) take the current time in seconds. An entry expires once now minus the time it was inserted is at least ttl. Expired entries return -1 and do not count toward capacity. Write the full class.", context:[
            (.other,"Implement an LRU cache with get and put, where get returns -1 for a missing key."),
            (.mine,"I'll use an OrderedDict and move a key to the end whenever it's read or written, and pop from the front when we're over capacity."),
            (.other,"Good. Let's extend it.")]),
        CodingCase(id:"X5", question:"Now the grid can be five thousand by five thousand, so recursion will blow the stack. And I want the size of the largest island, not the count. Write largest_island(grid) where grid is a list of strings.", context:[
            (.other,"Given a grid of ones and zeros, count the islands. Cells connect up, down, left and right."),
            (.mine,"I'd run a DFS from every unvisited land cell and count how many times I start one."),
            (.other,"Okay.")]),
        CodingCase(id:"X6", question:"Two follow-ups. When several jobs are ready at the same time, run them in alphabetical order so the output is deterministic. And if there's a cycle, raise ValueError. Also, a dependency might not appear as a key; treat it as a job with no dependencies. Write order(jobs).", context:[
            (.other,"We run build jobs with dependencies. Write order(jobs), where jobs maps a job name to the list of jobs it depends on, and return a valid run order as a list."),
            (.mine,"That's a topological sort. I'd use Kahn's algorithm with in-degrees and a queue."),
            (.other,"Good.")]),
        CodingCase(id:"X7", question:"Change it so each character may appear at most twice in the window, and return the substring itself instead of its length. If there are several, return the leftmost one. Call it longest_twice(s).", context:[
            (.other,"Find the length of the longest substring without repeating characters."),
            (.mine,"Sliding window. I keep a map from each character to its last index and move the left edge past a repeat."),
            (.other,"Right.")]),
        CodingCase(id:"X8", question:"Now the scores arrive as a stream of updates, and an item's latest score replaces its old one. Write a class TopK with update(item_id, score) and top(k), which returns item ids by score from highest to lowest, breaking ties by the smaller id.", context:[
            (.other,"Our recommender gives each item a score. Write top_k(scores, k) that returns the ids of the k highest-scoring items, where scores is a dict."),
            (.mine,"I'd use heapq.nlargest on the items, so it's n log k."),
            (.other,"Okay, but in production it's not a static dict.")]),
    ]
}
