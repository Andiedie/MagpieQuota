package fun.ssoo.quotapace;

import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;

public final class SyncJob extends JobService {
    static void start(Context c) {
        JobScheduler scheduler = c.getSystemService(JobScheduler.class);
        scheduler.schedule(new JobInfo.Builder(471, new ComponentName(c, SyncJob.class))
                .setOverrideDeadline(0).build());
    }
    @Override public boolean onStartJob(JobParameters params) {
        Sync.fetch(this, "summary", () -> jobFinished(params, false));
        return true;
    }
    @Override public boolean onStopJob(JobParameters params) { return false; }
}
