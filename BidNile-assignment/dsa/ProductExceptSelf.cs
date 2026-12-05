
public class Solution
{
    
    public int[] ProductExceptSelf(int[] nums)
    {
        int n = nums.Length;
        int[] prefix = new int[n];
        int[] suffix = new int[n];
        int[] answer = new int[n];

        prefix[0] = 1;                                   
        for (int i = 1; i < n; i++)
            prefix[i] = prefix[i - 1] * nums[i - 1];

        suffix[n - 1] = 1;                               
        for (int i = n - 2; i >= 0; i--)
            suffix[i] = suffix[i + 1] * nums[i + 1];

        for (int i = 0; i < n; i++)
            answer[i] = prefix[i] * suffix[i];

        return answer;
    }

  

public static class Program
{
    public static void Main()
    {
        var s = new Solution();
        int[][] cases = { new[] { 1, 2, 3, 4 }, new[] { -1, 1, 0, -3, 3 } };
        foreach (var c in cases)
        {
            System.Console.WriteLine(string.Join(",", s.ProductExceptSelf(c)));
            System.Console.WriteLine(string.Join(",", s.ProductExceptSelfO1(c)));
        }
    }
}
