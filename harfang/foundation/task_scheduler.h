// HARFANG(R) Released under GPL/LGPL/Commercial Licence, see licence.txt for details.

#pragma once

#include <condition_variable>
#include <deque>
#include <functional>
#include <mutex>
#include <thread>
#include <vector>

namespace hg {

/// Bounded CPU executor. Destruction drains accepted work and joins the workers.
class TaskScheduler {
public:
	TaskScheduler(size_t workers, size_t queue_capacity);
	~TaskScheduler();

	TaskScheduler(const TaskScheduler &) = delete;
	TaskScheduler &operator=(const TaskScheduler &) = delete;

	bool Submit(std::function<void()> task);

private:
	void Work();
	void Stop();

	const size_t queue_capacity;
	std::mutex mutex;
	std::condition_variable ready;
	std::deque<std::function<void()>> queue;
	std::vector<std::thread> workers;
	bool stopping{};
};

} // namespace hg
